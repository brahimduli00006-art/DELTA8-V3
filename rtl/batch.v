// Moteur de lots. Une matrice pour 1 à 512 vecteurs, retours dans l'ordre.
// Commandes exclusives à l'arrêt : load_w, puis push par vecteur, puis run.
// L'hôte garantit qu'il a chargé au moins count entrées avant run.
// Le contenu des mémoires reste intact après run. La prochaine série de
// push repart à zéro. Les commandes reçues pendant busy sont ignorées.
`default_nettype none
module batch(
    input  wire clk, rst,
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
    // Chaque banque physique de l'iCE40 en mode 512 x 8 stocke un octet.
    // Pas d'effacement des RAM au reset. Seuls les indices du lot sont valides.
    (* ram_style = "block" *) reg [31:0]  inputs_ram  [0:511];
    (* ram_style = "block" *) reg [127:0] outputs_ram [0:511];
    reg [31:0] head;
    reg [127:0] result;
    reg [9:0] push_ptr;
    reg [8:0] next_read, write_ptr, last;
    reg active, pending, complete;
    wire core_busy, core_done;
    wire [127:0] core_y;

    assign busy = active;
    assign done = complete;
    assign rd_y = result;

    wire idle = !active && !rst;
    wire load = idle && load_w;
    wire launch = idle && !load_w && run && count != 0 && count <= 10'd512;
    wire store = idle && !load_w && !run && push && !push_ptr[9];
    wire issue = active && pending && !core_busy && !rst;
    wire retire = active && core_done && !rst;

    v3core core (
        .clk(clk), .rst(rst), .load_w(load), .weights(weights),
        .start(issue), .x(head), .busy(core_busy), .done(core_done), .y(core_y)
    );

    // Précharger l'entrée 0 au front de run. Tant que le cœur bloque,
    // conserver la même entrée. Chaque acceptation prépare la suivante.
    // Le retour de next_read à 0 marque la fin d'un lot de 512 vecteurs.
    always @(posedge clk) begin
        if (store) inputs_ram[push_ptr[8:0]] <= x;
        if (launch || issue)
            head <= inputs_ram[active ? next_read : 9'd0];
        if (retire) outputs_ram[write_ptr] <= core_y;
        // Lecture synchrone à un cycle, uniquement hors traitement.
        // Présenter rd_index avant un front suivant la montée de done.
        if (!active) result <= outputs_ram[rd_index];
    end

    always @(posedge clk) begin
        if (rst) begin
            active <= 0;
            pending <= 0;
            complete <= 0;
            push_ptr <= 0;
            next_read <= 0;
            write_ptr <= 0;
            last <= 0;
        end else begin
            complete <= 0;
            if (load || launch) push_ptr <= 0;
            else if (store) push_ptr <= push_ptr + 1'b1;

            if (launch) begin
                active <= 1;
                pending <= 1;
                last <= count[8:0] - 9'd1;
                next_read <= 9'd1;
                write_ptr <= 0;
            end else begin
                if (issue) begin
                    next_read <= next_read + 1'b1;
                    if (next_read == last + 9'd1) pending <= 0;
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
endmodule
`default_nettype wire
