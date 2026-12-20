// DELTA8 V3. FPGA iCEBreaker. 12 MHz, UART 1 000 000 bauds, 8N1.
// W + 16 octets : poids. B ou C + N sur deux octets + N x 4 octets : lot.
// R ou K : réutiliser les entrées. B et R renvoient les 8 résultats signés.
// C et K renvoient seulement l'indice de la plus grande sortie par vecteur.
// Une seule commande à la fois. Convention petit-boutiste.
`default_nettype none
module top(input wire CLK, input wire RX, output wire TX
`ifdef CLOCK24
    ,input wire ready
`endif
    );
    reg [3:0] boot = 0;
    wire reset = !(&boot);
`ifdef CLOCK24
    always @(posedge CLK)
        if (!ready) boot <= 0;
        else if (reset) boot <= boot + 1'b1;
`else
    always @(posedge CLK) if (reset) boot <= boot + 1'b1;
`endif

    // Réception avec synchroniseur à deux étages. Chaque bit dure 12 cycles.
    reg [1:0] sync_rx = 2'b11;
    reg [3:0] rx_timer;
    reg [3:0] rx_phase;
    reg [7:0] rx_byte;
    reg rx_valid, rx_error;
    always @(posedge CLK) begin
        sync_rx <= {sync_rx[0], RX};
        rx_valid <= 0;
        rx_error <= 0;
        if (reset) begin
            rx_phase <= 0;
            rx_timer <= 0;
            rx_byte <= 0;
        end else if (rx_phase == 0) begin
            if (!sync_rx[1]) begin
                rx_timer <= 5;
                rx_phase <= 1;
            end
        end else if (rx_timer != 0) begin
            rx_timer <= rx_timer - 1'b1;
        end else begin
            rx_timer <= 11;
            rx_phase <= rx_phase + 1'b1;
            case (rx_phase)
                1: if (sync_rx[1]) rx_phase <= 0; // Fausse détection.
                10: begin
                    rx_valid <= sync_rx[1];
                    rx_error <= !sync_rx[1];
                    rx_phase <= 0;
                end
                default: rx_byte <= {sync_rx[1], rx_byte[7:1]};
            endcase
        end
    end

    reg [127:0] packet;
`ifdef QUANT
    // Q0 à Q7, codés 0x30..37 (lot déjà chargé) ou 0x60..67 (lot neuf).
    // Sortie = saturation INT8 de floor(score / 2^q). 8 octets par vecteur.
    reg compact;
    reg [2:0] qshift;
    localparam QUANTIZE=16;
    reg [7:0] lo_byte;
    wire signed [15:0] scaled=$signed({packet[7:0],lo_byte}) >>> qshift;
    wire [7:0] small_result = scaled>16'sd127 ? 8'h7f :
        scaled< -16'sd128 ? 8'h80 : scaled[7:0];
`endif
    reg [9:0] count;
    reg [8:0] row;
    reg [4:0] left;
    reg [19:0] gap;
    reg load_w, push, run, have_w, have_x, classes;
    wire complete, working;
`ifdef POST
    reg [95:0] bias;
    reg relu, setting_bias;
`endif
    wire [127:0] values;
`ifdef DUAL
    batch2 unit3(
`ifdef POST
        .bias(bias), .relu(relu),
`endif
`else
    batch unit3(
`endif
      .clk(CLK), .rst(reset), .load_w(load_w), .weights(packet),
      .push(push), .x(packet[127:96]), .run(run), .count(count),
      .rd_index(row), .rd_y(values), .busy(working), .done(complete)
    );
    localparam IDLE=0, WEIGHTS=1, NLO=2, NHI=3, DATA=4, LAUNCH=5,
               WAIT_BATCH=6, SEND=7, READ_RAM=8, COPY=9, BEST=10;
    reg [4:0] state;
    reg [3:0] tx_timer, tx_bit;
`ifdef CACHE
    // S ajoute une matrice à la banque. H choisit une matrice par indice.
    // F remet le compteur à zéro sans changer la matrice active.
    localparam SEL_LO=11, SEL_HI=12, STORE=13, RD_FIRST=14, RD_NEXT=15;
    reg [13:0] slots;
    reg saving;
    reg [16:0] address;
    wire [15:0] word_out;
    wire [15:0] word_in = packet[{address[2:0],4'b0} +: 16];
    wire acc = state==STORE || state==RD_FIRST || state==RD_NEXT;
    coeff_store store(.clk(CLK),.en(acc),.we(state==STORE),
                      .addr(address),.din(word_in),.dout(word_out));
`endif
    reg [9:0] tx_frame = 10'h3ff;
    reg header, stream;
    reg [2:0] current, winner;
    reg signed [15:0] maximum;
    wire signed [15:0] candidate=packet[15:0];
    wire better = candidate > maximum;
    wire [2:0] argmax = better ? current : winner;
    assign TX = tx_frame[0];
    task automatic send_byte(input [7:0] data, input is_header);
      begin
        tx_frame <= {1'b1, data, 1'b0}; tx_timer <= 11;
        tx_bit <= 0; state <= SEND; header <= is_header;
      end
    endtask
`ifdef POST
    wire [127:0] incoming={rx_byte,packet[127:8]};
    integer b;
`endif
    always @(posedge CLK) begin
        run <= 0; load_w <= 0; push <= 0;
        if (reset) begin
            state <= IDLE; have_w <= 0; have_x <= 0; classes <= 0;
            row <= 0; count <= 0; left <= 0; gap <= 0;
            tx_frame <= 10'h3ff; tx_timer <= 0; tx_bit <= 0;
            header <= 0; stream <= 0; current <= 0; winner <= 0; maximum <= 0;
            packet <= 0;
`ifdef QUANT
            compact <= 0; qshift <= 0;
`endif
`ifdef POST
            bias <= 0; relu <= 0; setting_bias <= 0;
`endif
`ifdef CACHE
            slots <= 0; address <= 0; saving <= 0;
`endif
        end else case (state)
            IDLE: if (rx_valid && !working) begin
                gap <= 0; left <= 0; stream <= 0;
                `ifdef CACHE
                saving <= rx_byte=="S";
`endif
`ifdef POST
                setting_bias <= rx_byte=="P";
`endif
`ifdef QUANT
                compact <= rx_byte[7:3]==5'b00110 || rx_byte[7:3]==5'b01100;
                qshift <= rx_byte[2:0];
`endif
                case (rx_byte)
`ifdef QUANT
                  8'h60,8'h61,8'h62,8'h63,8'h64,8'h65,8'h66,8'h67:
                    begin classes<=0; state<=NLO; have_x<=0; end
                  8'h30,8'h31,8'h32,8'h33,8'h34,8'h35,8'h36,8'h37:
                    begin
                        classes<=0;
                        if (have_w && have_x) state<=LAUNCH;
                        else send_byte(8'h15,0);
                    end
`endif
`ifdef POST
                  "Z": begin bias<=0; relu<=0; send_byte(8'h06,0); end
                  "P": begin state <= WEIGHTS; left <= 16; end
`endif
`ifdef CACHE
                  "F": begin slots <= 0; send_byte(8'h06,0); end
                  "H": state <= SEL_LO;
                  "S",
`endif
                  "W": begin state <= WEIGHTS; left <= 16; end
                  "B","C": begin
                    classes <= rx_byte=="C"; state <= NLO; have_x <= 0;
                  end
                  "R","K": begin
                    classes <= rx_byte=="K";
                    if (have_w && have_x) state <= LAUNCH;
                    else send_byte(8'h15,0);
                  end
                  default: send_byte(8'h15,0);
                endcase
            end
            WEIGHTS,NLO,NHI,DATA: begin
                if (rx_error || (&gap)) begin
                    state <= IDLE;
                    if (state==DATA) begin have_w <= 0; have_x <= 0; end
                end else if (rx_valid) begin
                    gap <= 0;
                    if (state==WEIGHTS) begin
                        packet <= {rx_byte, packet[127:8]}; left <= left-1'b1;
                        if (left==1) begin
                            `ifdef CACHE
`ifdef POST
                            if (setting_bias) begin
                                for (b=0;b<8;b=b+1) bias[b*12 +:12] <= incoming[16*b +:12];
                                relu <= 1; send_byte(8'h06,0);
                            end else
`endif
                            if (saving) begin
                                if (slots==8512) send_byte(8'h15,0);
                                else begin address <= {slots,3'b0}; state <= STORE; end
                            end else
`endif
                            begin
                                load_w <= 1; have_w <= 1; send_byte(8'h06,0);
                            end
                        end
                    end else if (state==NLO) begin
                        count[7:0] <= rx_byte; state <= NHI;
                    end else if (state==NHI) begin
                        if (!have_w || {rx_byte,count[7:0]}==0 || {rx_byte,count[7:0]}>512)
                            send_byte(8'h15,0);
                        else begin
                            count[9:8] <= rx_byte[1:0]; row <= 0;
                            state <= DATA; left <= 4;
                        end
                    end else begin
                        packet <= {rx_byte, packet[127:8]};
                        if (left==1) begin
                            push <= 1; left <= 4; row <= row+1'b1;
                            if (row==count[8:0]-1'b1) begin have_x <= 1; state <= LAUNCH; end
                        end else left <= left-1'b1;
                    end
                end else gap <= gap+1'b1;
            end
`ifdef CACHE
            SEL_LO,SEL_HI: begin
                if (rx_error || (&gap)) state <= IDLE;
                else if (rx_valid) begin
                    gap <= 0;
                    if(state==SEL_LO) begin
                        address[10:3] <= rx_byte; state <= SEL_HI;
                    end else if ({rx_byte,address[10:3]} >= {2'b0,slots})
                        send_byte(8'h15,0);
                    else begin
                        address <= {rx_byte[5:0],address[10:3],3'b0}; state <= RD_FIRST;
                    end
                end else gap <= gap+1'b1;
            end
            STORE: begin
                if (address[2:0]==7) begin
                    slots <= slots+1'b1; have_w <= 1; load_w <= 1;
                    send_byte(8'h06,0);
                end else address <= address+1'b1;
            end
            RD_FIRST: begin
                address <= address+1'b1; left <= 8; state <= RD_NEXT;
            end
            RD_NEXT: begin
                packet <= {word_out,packet[127:16]};
                if (address[2:0]!=7) address <= address+1'b1;
                left <= left-1'b1;
                if(left==1) begin
                    have_w <= 1; load_w <= 1; send_byte(8'h06,0);
                end
            end
`endif
            LAUNCH: begin run <= 1; state <= WAIT_BATCH; row <= 0; end
            WAIT_BATCH: if (complete) begin
                stream <= 1;
                left <= 0;
`ifdef QUANT
                if(compact) send_byte(8'hd3,1); else
`endif
                send_byte(classes ? 8'hc3 : 8'ha3,1);
            end
            READ_RAM: state <= COPY;
`ifdef QUANT
            QUANTIZE: begin
                lo_byte <= packet[15:8];
                packet <= {16'b0,packet[127:16]};
                left <= left-1'b1;
                send_byte(small_result,0);
            end
`endif
            COPY: begin
`ifdef QUANT
                if (compact) begin lo_byte<=values[7:0]; packet<={8'b0,values[127:8]}; left<=8; state<=QUANTIZE; end else
`endif
                if (classes) begin
                    state <= BEST; current <= 1; winner <= 0;
                    maximum <= values[15:0]; packet <= {16'b0,values[127:16]};
                end else begin
                    packet <= {8'b0,values[127:8]}; left <= 15;
                    send_byte(values[7:0],0);
                end
            end
            BEST: begin
                if (better) begin maximum <= candidate; winner <= current; end
                packet <= {16'b0,packet[127:16]}; current <= current+1'b1;
                if (current==7) begin left <= 0; send_byte({5'b0,argmax},0); end
            end
            SEND: begin
                if (tx_timer!=0) tx_timer <= tx_timer-1'b1;
                else if (tx_bit!=9) begin
                    tx_timer <= 11; tx_frame <= {1'b1, tx_frame[9:1]};
                    tx_bit <= tx_bit+1'b1;
                end else if (header) begin header <= 0; state <= READ_RAM; end
`ifdef QUANT
                else if (compact && left!=0) state<=QUANTIZE;
`endif
                else if (left!=0) begin
                    send_byte(packet[7:0],0);
                    packet <= {8'b0, packet[127:8]}; left <= left-1'b1;
                end else if (stream && row!=count[8:0]-1'b1) begin
                    row <= row+1'b1; state <= READ_RAM;
                end
                else state <= IDLE;
            end
            default: state <= IDLE;
        endcase
    end
endmodule
`default_nettype wire
