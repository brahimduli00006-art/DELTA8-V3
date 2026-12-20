// Delta8 V2. Au front qui accepte x, compter les colonnes non nulles
// et les colonnes modifiees. Ne garder ensuite que le chemin le plus court.
// ADAPTIVE=0 fournit le temoin qui omet les seuls zeros de l'entree.
module event8 #(parameter ADAPTIVE=1) (
    input wire clk, input wire rst, input wire load_w,
    input wire [127:0] weights, input wire start, input wire force_direct,
    input wire [31:0] x, output reg busy, output reg done,
    output reg used_delta, output reg [3:0] terms, output reg [127:0] y
);
    reg [127:0] w;
    reg [31:0] prev_x;
    reg have_prev;
    reg [3:0] pending;
    reg signed [8:0] data [0:3];
    wire [3:0] nonzero, changed;
    wire signed [8:0] original [0:3];
    wire signed [8:0] diff [0:3];
    function [2:0] count4;
        input [3:0] a;
        begin
            count4={2'b0,a[0]}+{2'b0,a[1]}+{2'b0,a[2]}+{2'b0,a[3]};
        end
    endfunction
    wire [2:0] na=count4(nonzero);
    wire [2:0] nd=count4(changed);
    wire take_delta=(ADAPTIVE!=0) && have_prev && !force_direct && nd<na;
    wire [1:0] index=pending[0] ? 2'd0 : (pending[1] ? 2'd1 :
                     (pending[2] ? 2'd2 : 2'd3));
    wire signed [8:0] factor=data[index];
    wire [3:0] rest=pending & (pending-4'd1);
    wire accept=!busy && !load_w && start;

    genvar c, r;
    generate for(c=0;c<4;c=c+1) begin : cols
        assign original[c]={x[c*8+7],x[c*8 +: 8]};
        assign diff[c]=original[c]-{prev_x[c*8+7],prev_x[c*8 +: 8]};
        assign changed[c]=x[c*8 +: 8]!=prev_x[c*8 +: 8];
        assign nonzero[c]=x[c*8 +: 8]!=0;
        always @(posedge clk)
            if(accept) data[c]<=take_delta ? diff[c] : original[c];
    end endgenerate

    generate for(r=0;r<8;r=r+1) begin : rows
        wire [15:0] row=w[16*r +: 16];
        wire signed [3:0] b=row[{index,2'b00} +: 4];
        wire signed [15:0] product=factor*b;
        always @(posedge clk) begin
            if(rst || (accept && !take_delta))
                y[r*16 +: 16]<=0;
            else if(busy && pending!=0)
                y[r*16 +: 16]<=y[r*16 +: 16]+product;
        end
    end endgenerate
    always @(posedge clk) begin
        if(rst) begin
            w<=0;prev_x<=0;have_prev<=0;busy<=0;done<=0;
            pending<=0;terms<=0;used_delta<=0;
        end else begin
            done<=0;
            if(busy) begin
                pending<=rest;
                if(rest==0) begin
                    busy<=0;done<=1;have_prev<=1;
                end
            end else if(load_w) begin
                w<=weights;have_prev<=0;
            end else if(start) begin
                pending<=take_delta ? changed : nonzero;
                terms<=take_delta ? {1'b0,nd} : {1'b0,na};
                used_delta<=take_delta;
                prev_x<=x;
                busy<=1;
            end
        end
    end
endmodule
