// Le banc pilote directement la cadence interne supposée de 24 MHz.
// Ce substitut n'essaie pas de modéliser le verrouillage analogique,
// la multiplication de fréquence, la gigue ou le démarrage du quartz.
module ideal_pll #(
    parameter FEEDBACK_PATH="SIMPLE", parameter PLLOUT_SELECT="GENCLK",
    parameter [3:0] DIVR=0, parameter [6:0] DIVF=63,
    parameter [2:0] DIVQ=5, parameter [2:0] FILTER_RANGE=1
)(
    input wire PACKAGEPIN, output wire PLLOUTCORE, PLLOUTGLOBAL,
    input wire EXTFEEDBACK, input wire [7:0] DYNAMICDELAY, output wire LOCK,
    input wire BYPASS,RESETB,LATCHINPUTVALUE,output wire SDO,input wire SDI,SCLK
);
    reg [2:0] warm=0;
    always @(posedge PACKAGEPIN) if(!(&warm)) warm<=warm+1'b1;
    assign LOCK=&warm;
    assign PLLOUTGLOBAL=PACKAGEPIN;
    assign PLLOUTCORE=PACKAGEPIN;
    assign SDO=0;
    initial if(DIVR!=0 || DIVF!=63 || DIVQ!=5 || FILTER_RANGE!=1) $fatal;
endmodule
