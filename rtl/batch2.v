// Version à deux voies. Les indices pairs vont au cœur v3core, les impairs
// au cœur v3logic. L'ordre logique des résultats reste celui des push.
// Même protocole que batch. La lecture est synchrone sur un cycle hors busy.
`default_nettype none
module batch2(
    input  wire clk, rst,
`ifdef POST
    input wire [95:0] bias,
    input wire relu,
`endif
    input  wire load_w,
    input  wire [127:0] weights,
    input  wire push,
    input  wire [31:0] x,
    input  wire run,
    input  wire [9:0] count,
    input  wire [8:0] rd_index,
    output wire [127:0] rd_y,
    output wire busy, done
);
    reg [9:0] push_ptr;
    reg read_odd;
    wire [1:0] running, finished;
    wire [127:0] lane_result [0:1];
    wire idle = !busy && !rst;
    wire load = idle && load_w;
    wire launch = idle && !load_w && run && count != 0 && count <= 10'd512;
    wire store = idle && !load_w && !run && push && !push_ptr[9];

    assign busy = |running;
    // La première voie terminée peut attendre l'autre sans perdre de données.
    assign done = !busy && (|finished);
    assign rd_y = read_odd ? lane_result[1] : lane_result[0];
    always @(posedge clk) begin
        if (rst || load || launch) push_ptr <= 0;
        else if (store) push_ptr <= push_ptr + 1'b1;
        if (!busy) read_odd <= rd_index[0];
    end

    genvar lane;
    generate for (lane=0; lane<2; lane=lane+1) begin : channel
        // En mode 256 x 16, chaque voie occupe 2 + 8 blocs mémoire.
        (* ram_style = "block" *) reg [31:0]  inputs_ram  [0:255];
        (* ram_style = "block" *) reg [127:0] outputs_ram [0:255];
        reg [31:0] head;
        reg [127:0] result;
        reg [7:0] next_read, write_ptr, last;
        reg active, pending, complete;
        wire core_busy, core_done;
        wire [127:0] core_y;
        // La voie paire prend le dernier élément d'un lot de taille impaire.
        wire [8:0] length = count[9:1] + {8'd0, (lane == 0) && count[0]};
        wire issue = active && pending && !core_busy && !rst;
        wire retire = active && core_done && !rst;

        assign running[lane] = active;
        assign finished[lane] = complete;
        assign lane_result[lane] = result;

        if (lane == 0) begin : even
            v3core core (
                .clk(clk), .rst(rst), .load_w(load), .weights(weights),
                .start(issue), .x(head), .busy(core_busy), .done(core_done), .y(core_y)
            );
        end else begin : odd
            v3logic core (
                .clk(clk), .rst(rst), .load_w(load), .weights(weights),
                .start(issue), .x(head), .busy(core_busy), .done(core_done), .y(core_y)
            );
        end

        // P ajoute un biais signé de 12 bits par ligne et active ReLU.
        // La somme tient sur 14 bits signés. Résultats entre 0 et 6143.
        wire [127:0] final_y;
`ifdef POST
        for (genvar rr=0;rr<8;rr=rr+1) begin : activation
            wire signed [11:0] off=bias[12*rr +:12];
            wire signed [13:0] raw=core_y[16*rr +:14];
            wire signed [13:0] val=raw + $signed({{2{off[11]}},off});
            wire signed [13:0] clipped=(relu && val[13]) ? 14'sd0 : val;
            assign final_y[16*rr +:16]={{2{clipped[13]}},clipped};
        end
`else
        assign final_y=core_y;
`endif
        // Une voie bloquée garde sa propre entrée en attente.
        always @(posedge clk) begin
            if (store && push_ptr[0] == (lane == 1))
                inputs_ram[push_ptr[8:1]] <= x;
            if (launch || issue)
                head <= inputs_ram[active ? next_read : 8'd0];
            if (retire) outputs_ram[write_ptr] <= final_y;
            if (!busy) result <= outputs_ram[rd_index[8:1]];
        end

        always @(posedge clk) begin
            if (rst) begin
                active <= 0;
                pending <= 0;
                complete <= 0;
                next_read <= 0;
                write_ptr <= 0;
                last <= 0;
            end else begin
                complete <= 0;
                if (launch) begin
                    active <= length != 0;
                    pending <= length != 0;
                    last <= length[7:0] - 8'd1;
                    next_read <= 8'd1;
                    write_ptr <= 0;
                end else begin
                    if (issue) begin
                        next_read <= next_read + 1'b1;
                        if (next_read == last + 8'd1) pending <= 0;
                    end
                    if (retire) begin
                        write_ptr <= write_ptr + 1'b1;
                        if (write_ptr == last) begin
                            complete <= 1;
                            active <= 0;
                        end
                    end
                end
            end
        end
    end endgenerate
endmodule
`default_nettype wire
