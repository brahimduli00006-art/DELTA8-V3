// Option : référence externe 12 MHz, horloge interne 24 MHz et UART 2 Mbauds.
// Le coeur top est identique. La PLL est un bloc matériel du FPGA UP5K.
`default_nettype none
module top24(input wire CLK, RX, output wire TX);
    wire osc,locked;
    SB_PLL40_PAD #(
        .FEEDBACK_PATH("SIMPLE"), .DIVR(4'd0), .DIVF(7'd63), .DIVQ(3'd5),
        .FILTER_RANGE(3'b001),.PLLOUT_SELECT("GENCLK")
    ) pll (
        .PACKAGEPIN(CLK), .PLLOUTGLOBAL(osc), .LOCK(locked),
        .RESETB(1'b1), .BYPASS(1'b0), .EXTFEEDBACK(1'b0),
        .DYNAMICDELAY(8'b0), .LATCHINPUTVALUE(1'b0), .SDI(1'b0), .SCLK(1'b0),
        .SDO(), .PLLOUTCORE()
    );
    reg [1:0] sync = 2'b00;
    always @(posedge osc) sync <= {sync[0],locked};
    top system24 (.CLK(osc),.RX(RX),.TX(TX),.ready(sync[1]));
endmodule
`default_nettype wire
