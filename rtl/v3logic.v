// Huit lignes de quatre coefficients 4 bits signés, quatre entrées 8 bits
// signées, huit sommes 16 bits signées. Les éléments 0 sont en poids faible.
// E : capture de x. E+1 : 32 produits. E+2 : 16 paires. E+3 : 8 résultats.
// Les commandes acceptées aux fronts successifs produisent des résultats
// successifs. done indique une validité par cycle, sans intervalle imposé.
module v3logic(
    input wire clk, rst, load_w, start,
    input wire [127:0] weights,
    input wire [31:0] x,
    output wire busy, done,
    output wire [127:0] y
);
    reg [127:0] w;
    reg [31:0] xv;
    reg [3:0] valid;
    assign busy = rst | load_w;
    assign done = valid[3];
    always @(posedge clk) begin
        if (rst) begin
            w <= 0;
            valid <= 0;
        end else begin
            valid <= {valid[2:0], start && !load_w};
            if (load_w) w <= weights;
            else if (start) xv <= x;
        end
    end

    // Tous les produits sont décomposés en base 4, sans les DSP de la carte.
    // Un coefficient b vaut b[1:0] + 4 * signed(b[3:2]).
    wire signed [9:0] ext [0:3];
    wire signed [9:0] twice [0:3];
    wire signed [9:0] triple [0:3];
    wire signed [9:0] minus [0:3];
    wire signed [9:0] minus2 [0:3];
    genvar j,r;
    generate for(j=0; j<4; j=j+1) begin : shared
        wire signed [7:0] a = xv[j*8 +: 8];
        assign ext[j] = {{2{a[7]}},a};
        assign twice[j] = ext[j] <<< 1;
        assign triple[j] = ext[j] + twice[j];
        assign minus[j] = -ext[j];
        assign minus2[j] = minus[j] <<< 1;
    end endgenerate
    generate for(r=0; r<8; r=r+1) begin : rows
        reg signed [11:0] pq [0:3];
        for(j=0; j<4; j=j+1) begin : logic_mul
            wire [3:0] coeff = w[16*r+4*j +: 4];
            reg signed [9:0] lo,hi;
            always @* begin
                case (coeff[1:0])
                    2'b00: lo=10'sd0;
                    2'b01: lo=ext[j];
                    2'b10: lo=twice[j];
                    2'b11: lo=triple[j];
                endcase
                case (coeff[3:2])
                    2'b00: hi=10'sd0;
                    2'b01: hi=ext[j];
                    2'b10: hi=minus2[j];
                    2'b11: hi=minus[j];
                endcase
            end
            always @(posedge clk)
                pq[j] <= $signed({{2{lo[9]}},lo}) + $signed({hi,2'b0});
        end
        reg signed [15:0] pair_a, pair_b, out;
        always @(posedge clk) begin
            pair_a <= $signed({{4{pq[0][11]}},pq[0]}) + $signed({{4{pq[1][11]}},pq[1]});
            pair_b <= $signed({{4{pq[2][11]}},pq[2]}) + $signed({{4{pq[3][11]}},pq[3]});
            if (rst) out <= 0;
            else if(valid[2]) out <= pair_a + pair_b;
        end
        assign y[16*r +: 16] = out;
    end endgenerate
endmodule
