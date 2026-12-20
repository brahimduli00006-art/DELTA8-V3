// Banque locale de 8 512 matrices de 8 x 4 poids INT4.
// Adresses 0..65535 en SPRAM, 65536..68095 en EBR. 1 mot = 16 bits.
// La lecture et l'écriture, mutuellement exclusives, sont synchrones.
`default_nettype none
module coeff_store(
    input wire clk,en,we, input wire [16:0] addr,
    input wire [15:0] din, output wire [15:0] dout
);
    wire [15:0] large_data [0:3];
    wire [15:0] small_data [0:9];
    reg [4:0] bank;
    wire [4:0] sel=addr[16] ? {1'b1,addr[11:8]} : {3'b0,addr[15:14]};
    always @(posedge clk) if(en) bank <= sel;
    genvar k;
    generate for (k=0;k<4;k=k+1) begin: large_bank
        wire cs = en && sel==k;
`ifdef SYNTHESIS
        SB_SPRAM256KA mem(
           .ADDRESS(addr[13:0]), .DATAIN(din), .MASKWREN(4'b1111), .WREN(we),
           .CHIPSELECT(cs), .CLOCK(clk), .STANDBY(1'b0), .SLEEP(1'b0),
           .POWEROFF(1'b1), .DATAOUT(large_data[k]));
`else
        reg [15:0] words [0:16383];
        reg [15:0] q;
        always @(posedge clk) if(cs) begin
            if(we) words[addr[13:0]] <= din;
            else q <= words[addr[13:0]];
        end
        assign large_data[k]=q;
`endif
    end
    for (k=0;k<10;k=k+1) begin: small_bank
        wire cs=en && sel==(16+k);
        (* ram_style="block" *) reg [15:0] words [0:255];
        reg [15:0] q;
        always @(posedge clk) begin
            if (cs && we) words[addr[7:0]] <= din;
            if (cs && !we) q <= words[addr[7:0]];
        end
        assign small_data[k]=q;
    end endgenerate
    assign dout=bank[4] ? small_data[bank[3:0]] : large_data[bank[1:0]];
endmodule
`default_nettype wire
