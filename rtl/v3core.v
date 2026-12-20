// Huit lignes de quatre coefficients 4 bits signés, quatre entrées 8 bits
// signées, huit sommes 16 bits signées. Les éléments 0 sont en poids faible.
// E : capture de x. E+1 : 32 produits. E+2 : 16 paires. E+3 : 8 résultats.
// Les commandes acceptées aux fronts successifs produisent des résultats
// successifs. done indique une validité par cycle, sans intervalle imposé.
module v3core(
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

    // La première paire de chaque ligne partage un DSP en mode 2 x 8x8.
    // Les deux autres produits utilisent une décomposition en base 4.
    // Un coefficient b vaut b[1:0] + 4 * signed(b[3:2]).
    wire signed [9:0] ext [0:1];
    wire signed [9:0] twice [0:1];
    wire signed [9:0] triple [0:1];
    wire signed [9:0] minus [0:1];
    wire signed [9:0] minus2 [0:1];
    genvar j,r;
    generate for(j=0; j<2; j=j+1) begin : shared
        wire signed [7:0] a = xv[16+j*8 +: 8];
        assign ext[j] = {{2{a[7]}},a};
        assign twice[j] = ext[j] <<< 1;
        assign triple[j] = ext[j] + twice[j];
        assign minus[j] = -ext[j];
        assign minus2[j] = minus[j] <<< 1;
    end endgenerate
    generate for(r=0; r<8; r=r+1) begin : rows
        wire signed [3:0] b0 = w[16*r   +: 4];
        wire signed [3:0] b1 = w[16*r+4 +: 4];
        wire signed [15:0] p0, p1;
`ifdef YOSYS
        // Deux produits indépendants et enregistrés, sans accumulation.
        SB_MAC16 #(
            .MODE_8x8(1'b1),
            .A_SIGNED(1'b1), .B_SIGNED(1'b1),
            .TOP_8x8_MULT_REG(1'b1), .BOT_8x8_MULT_REG(1'b1),
            .TOPOUTPUT_SELECT(2'b10), .BOTOUTPUT_SELECT(2'b10)
        ) dsp (
            .CLK(clk), .CE(1'b1), .A(xv[15:0]),
            .B({{4{b1[3]}},b1,{4{b0[3]}},b0}), .C(16'b0), .D(16'b0),
            .AHOLD(1'b0), .BHOLD(1'b0), .CHOLD(1'b0), .DHOLD(1'b0),
            .IRSTTOP(1'b0), .IRSTBOT(1'b0), .ORSTTOP(1'b0), .ORSTBOT(1'b0),
            .OLOADTOP(1'b0), .OLOADBOT(1'b0), .ADDSUBTOP(1'b0), .ADDSUBBOT(1'b0),
            .OHOLDTOP(1'b0), .OHOLDBOT(1'b0), .CI(1'b0), .ACCUMCI(1'b0),
            .SIGNEXTIN(1'b0), .O({p1,p0}), .CO(), .ACCUMCO(), .SIGNEXTOUT()
        );
`else
        reg signed [15:0] q0, q1;
        always @(posedge clk) begin
            q0 <= $signed(xv[7:0]) * b0;
            q1 <= $signed(xv[15:8]) * b1;
        end
        assign p0 = q0;
        assign p1 = q1;
`endif
        reg signed [11:0] pq [0:1];
        for(j=0; j<2; j=j+1) begin : logic_mul
            wire [3:0] coeff = w[16*r+8+4*j +: 4];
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
            pair_a <= p0 + p1;
            pair_b <= $signed({{4{pq[0][11]}},pq[0]}) + $signed({{4{pq[1][11]}},pq[1]});
            if (rst) out <= 0;
            else if(valid[2]) out <= pair_a + pair_b;
        end
        assign y[16*r +: 16] = out;
    end endgenerate
endmodule
