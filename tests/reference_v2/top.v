// Démonstrateur iCEBreaker. Horloge de 12 MHz. UART 115200, 8N1.
// Une seule commande en vol. Les octets de poids faible passent en premier.
// W + 16 octets de poids -> 06.
// X (adaptatif) ou D (direct) + 4 octets -> état puis 8 entiers de 16 bits.
// Une commande de calcul sans poids reçoit 15 (NAK en hexadécimal).
`default_nettype none
module top(input wire CLK, input wire RX, output wire TX);
    reg [3:0] boot = 0;
    wire reset = !(&boot);
    always @(posedge CLK) if (reset) boot <= boot + 1'b1;

    // Réception avec synchroniseur à deux étages. Chaque bit dure 104 cycles.
    reg [1:0] sync_rx = 2'b11;
    reg [6:0] rx_timer;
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
                rx_timer <= 51;
                rx_phase <= 1;
            end
        end else if (rx_timer != 0) begin
            rx_timer <= rx_timer - 1'b1;
        end else begin
            rx_timer <= 103;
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

    // Le même registre sert à l'entrée et à la sortie, à tour de rôle.
    reg [127:0] packet;
    reg load_w, start, force_direct, have_weights;
    wire busy, done, used_delta;
    wire [3:0] planes;
    wire [127:0] y;
`ifdef EVENTS
`ifdef ZERO_ONLY
    event8 #(.ADAPTIVE(0)) u (
`else
    event8 #(.ADAPTIVE(1)) u (
`endif
        .clk(CLK),.rst(reset),.load_w(load_w),.weights(packet),
        .start(start),.force_direct(force_direct),.x(packet[127:96]),
        .busy(busy),.done(done),.used_delta(used_delta),.terms(planes),.y(y)
    );
`elsif MAC_REFERENCE
    // Même liaison série, indication de marche directe sur quatre cycles.
    assign used_delta=0;
    assign planes=4;
    mac8 u(.clk(CLK),.rst(reset),.load_w(load_w),.weights(packet),
           .start(start),.x(packet[127:96]),.busy(busy),.done(done),.y(y));
`else
`ifdef DIRECT_ONLY
    delta8 #(.ADAPTIVE(0)) u (
`else
    delta8 #(.ADAPTIVE(1)) u (
`endif
        .clk(CLK), .rst(reset), .load_w(load_w), .weights(packet),
        .start(start), .force_direct(force_direct), .x(packet[127:96]),
        .busy(busy), .done(done), .used_delta(used_delta), .planes(planes), .y(y)
    );

`endif
    localparam IDLE = 2'd0, RECEIVE = 2'd1, COMPUTE = 2'd2, SEND = 2'd3;
    reg [1:0] state;
    reg write_weights;
    reg [4:0] remaining;
    reg [19:0] gap;
    reg [9:0] tx_frame = 10'h3ff;
    reg [6:0] tx_timer;
    reg [3:0] tx_bit;
    assign TX = tx_frame[0];

    always @(posedge CLK) begin
        start <= 0;
        load_w <= 0;
        if (reset) begin
            state <= IDLE;
            have_weights <= 0;
            force_direct <= 0;
            write_weights <= 0;
            packet <= 0;
            remaining <= 0;
            gap <= 0;
            tx_timer <= 0;
            tx_bit <= 0;
            tx_frame <= 10'h3ff;
        end else case (state)
            IDLE: if (rx_valid && !busy &&
                       (rx_byte == "W" || rx_byte == "X" || rx_byte == "D")) begin
                write_weights <= (rx_byte == "W");
                force_direct <= (rx_byte == "D");
                remaining <= (rx_byte == "W") ? 5'd16 : 5'd4;
                gap <= 0;
                state <= RECEIVE;
            end
            RECEIVE: begin
                // Après environ 87 ms sans octet ou un arrêt mal formé,
                // abandonner le paquet sans toucher aux poids déjà validés.
                if (rx_error || (&gap)) state <= IDLE;
                else if (rx_valid) begin
                    packet <= {rx_byte, packet[127:8]};
                    remaining <= remaining - 1'b1;
                    gap <= 0;
                    if (remaining == 1) begin
                        if (write_weights || !have_weights) begin
                            load_w <= write_weights;
                            have_weights <= write_weights;
                            tx_frame <= {1'b1, (write_weights ? 8'h06 : 8'h15), 1'b0};
                            tx_timer <= 103;
                            tx_bit <= 0;
                            state <= SEND;
                        end else begin
                            start <= 1;
                            state <= COMPUTE;
                        end
                    end
                end else gap <= gap + 1'b1;
            end
            COMPUTE: if (done) begin
                packet <= y;
                remaining <= 16;
                tx_frame <= {1'b1, 3'b100, used_delta, planes, 1'b0};
                tx_timer <= 103;
                tx_bit <= 0;
                state <= SEND;
            end
            SEND: begin
                if (tx_timer != 0) tx_timer <= tx_timer - 1'b1;
                else begin
                    tx_timer <= 103;
                    if (tx_bit != 9) begin
                        tx_frame <= {1'b1, tx_frame[9:1]};
                        tx_bit <= tx_bit + 1'b1;
                    end else if (remaining != 0) begin
                        tx_frame <= {1'b1, packet[7:0], 1'b0};
                        packet <= {8'd0, packet[127:8]};
                        remaining <= remaining - 1'b1;
                        tx_bit <= 0;
                    end else state <= IDLE;
                end
            end
        endcase
    end
endmodule
`default_nettype wire
