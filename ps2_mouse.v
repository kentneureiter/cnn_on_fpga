`timescale 1ns / 1ps
// ps2_mouse.v
// PS/2 mouse receiver for the Basys 3. The board's USB chip turns a USB mouse into PS/2 signals
// on two pins (PS2Clk, PS2Data). Both lines are "open drain": anyone may pull them low, nobody
// drives them high (a pull-up resistor does that). So this module only ever drives 0 or lets go (z).
//
// 1. After reset it sends one command to the mouse, 0xF4 "enable data reporting".
//    To send, the host holds the clock low for >100 us, pulls data low, releases the clock,
//    then puts one bit on the data line after each falling clock edge that the mouse generates.
// 2. The mouse answers 0xFA (acknowledge). 'enabled' goes high.
// 3. From then on, every time the mouse moves or a button changes, it sends a 3-byte packet:
//      byte 0: {Y overflow, X overflow, Y sign, X sign, 1, middle, right, left}
//      byte 1: X movement (low 8 bits), byte 2: Y movement (low 8 bits; positive = up)
//    Each byte is an 11-bit frame read on falling clock edges: start(0), 8 data bits LSB first,
//    odd parity, stop(1).
// If no 0xFA arrives, the command is sent again after RETRY_TIMEOUT. Pressing reset re-sends it too
// (useful if the mouse was unplugged and plugged back in).

module ps2_mouse #(
    parameter INIT_DELAY    = 5_000_000,    // 50 ms after reset before the first command
    parameter RETRY_TIMEOUT = 50_000_000,   // 0.5 s without an acknowledge -> send again
    parameter INHIBIT       = 15_000,       // hold clock low 150 us to request sending
    parameter FRAME_TIMEOUT = 200_000       // 2 ms with no clock edge -> abandon a half-received byte
)(
    input  wire              clk,           // 100 MHz
    input  wire              rst,
    inout  wire              ps2_clk,
    inout  wire              ps2_data,
    output reg               enabled,       // mouse acknowledged the enable command
    output reg               pkt_valid,     // one-cycle pulse when a packet arrives
    output reg               btn_l,
    output reg               btn_r,
    output reg signed [8:0]  dx,            // movement right is positive
    output reg signed [8:0]  dy             // movement up is positive
);

    // ---------------- open-drain outputs ----------------
    reg clk_low, data_low;                  // 1 = pull the line low, 0 = let go
    assign ps2_clk  = clk_low  ? 1'b0 : 1'bz;
    assign ps2_data = data_low ? 1'b0 : 1'bz;

    // ---------------- synchronize and filter the inputs ----------------
    reg [2:0] clk_s, dat_s;
    always @(posedge clk) begin
        clk_s <= {clk_s[1:0], ps2_clk};
        dat_s <= {dat_s[1:0], ps2_data};
    end

    // the clock edge must stay put for 32 cycles before it counts (ignores noise and slow edges)
    reg       clk_f   = 1'b1;
    reg       clk_f_d = 1'b1;
    reg [4:0] flt;
    always @(posedge clk) begin
        if (rst) begin
            clk_f <= 1'b1; flt <= 0;
        end else if (clk_s[2] == clk_f) begin
            flt <= 0;
        end else if (flt == 5'd31) begin
            clk_f <= clk_s[2]; flt <= 0;
        end else begin
            flt <= flt + 1;
        end
        clk_f_d <= clk_f;
    end
    wire fall = clk_f_d & ~clk_f;           // one-cycle pulse on each falling clock edge
    wire din  = dat_s[2];

    // ---------------- main state machine ----------------
    localparam S_WAIT    = 3'd0,   // wait before (re)sending the command
               S_INHIBIT = 3'd1,   // hold clock low
               S_START   = 3'd2,   // pull data low (start bit), then let the clock go
               S_TX      = 3'd3,   // send 10 bits: 8 data, parity, stop
               S_TXACK   = 3'd4,   // wait for the mouse's acknowledge clock
               S_RX      = 3'd5;   // receive bytes

    localparam [7:0] CMD = 8'hF4;
    wire [9:0] tx_bits = {1'b1, ~^CMD, CMD};    // stop, odd parity, data (sent LSB first)

    reg [2:0]  state;
    reg [25:0] timer;
    reg [3:0]  bit_cnt;
    reg [10:0] rx_sr;
    reg [3:0]  rx_cnt;
    reg [17:0] idle;                        // cycles since the last falling edge
    reg [1:0]  idx;                         // which byte of the packet is next
    reg [7:0]  b0, b1;

    // a complete, error-free byte has just been shifted in
    wire [10:0] frame    = {din, rx_sr[10:1]};
    wire        frame_ok = (frame[0] == 1'b0) && (frame[10] == 1'b1) && (^frame[9:1] == 1'b1);
    wire [7:0]  rx_byte  = frame[8:1];

    always @(posedge clk) begin
        pkt_valid <= 1'b0;

        if (rst) begin
            state    <= S_WAIT;
            timer    <= 0;
            clk_low  <= 1'b0;
            data_low <= 1'b0;
            enabled  <= 1'b0;
            bit_cnt  <= 0;
            rx_cnt   <= 0;
            idle     <= 0;
            idx      <= 0;
            btn_l    <= 1'b0;
            btn_r    <= 1'b0;
            dx       <= 0;
            dy       <= 0;
        end else begin
            timer <= timer + 1;
            idle  <= fall ? 18'd0 : (idle == 18'h3FFFF ? idle : idle + 1);

            case (state)
                S_WAIT: begin
                    clk_low  <= 1'b0;
                    data_low <= 1'b0;
                    if (timer >= INIT_DELAY) begin
                        timer <= 0;
                        state <= S_INHIBIT;
                    end
                end

                S_INHIBIT: begin
                    clk_low <= 1'b1;                    // "I want to talk"
                    if (timer >= INHIBIT) begin
                        timer    <= 0;
                        data_low <= 1'b1;               // start bit
                        state    <= S_START;
                    end
                end

                S_START: begin
                    if (timer >= 100) begin             // 1 us with data low, then release the clock
                        clk_low <= 1'b0;
                        bit_cnt <= 0;
                        timer   <= 0;
                        state   <= S_TX;
                    end
                end

                S_TX: begin
                    if (fall) begin                     // mouse pulled the clock low: put out the next bit
                        data_low <= ~tx_bits[bit_cnt];
                        if (bit_cnt == 4'd9) state <= S_TXACK;
                        bit_cnt <= bit_cnt + 1;
                    end
                    if (timer >= RETRY_TIMEOUT) begin   // mouse never clocked: start over
                        data_low <= 1'b0;
                        timer    <= 0;
                        state    <= S_INHIBIT;
                    end
                end

                S_TXACK: begin
                    data_low <= 1'b0;
                    if (fall) begin                     // the mouse's acknowledge bit
                        rx_cnt <= 0;
                        idx    <= 0;
                        timer  <= 0;
                        state  <= S_RX;
                    end
                    if (timer >= RETRY_TIMEOUT) begin
                        timer <= 0;
                        state <= S_INHIBIT;
                    end
                end

                S_RX: begin
                    // abandon a byte that stopped halfway, and resynchronize packets after a pause
                    if (idle == FRAME_TIMEOUT) begin
                        rx_cnt <= 0;
                        idx    <= 0;
                    end

                    if (fall) begin
                        rx_sr <= frame;
                        if (rx_cnt == 4'd10) begin
                            rx_cnt <= 0;
                            if (frame_ok) begin
                                if (!enabled) begin
                                    if (rx_byte == 8'hFA) enabled <= 1'b1;   // acknowledge
                                end else begin
                                    case (idx)
                                        2'd0: if (rx_byte[3]) begin          // bit 3 is always 1 in byte 0
                                                  b0  <= rx_byte;
                                                  idx <= 2'd1;
                                              end
                                        2'd1: begin
                                                  b1  <= rx_byte;
                                                  idx <= 2'd2;
                                              end
                                        default: begin
                                                  btn_l     <= b0[0];
                                                  btn_r     <= b0[1];
                                                  dx        <= b0[6] ? 9'sd0 : {b0[4], b1};
                                                  dy        <= b0[7] ? 9'sd0 : {b0[5], rx_byte};
                                                  pkt_valid <= 1'b1;
                                                  idx       <= 2'd0;
                                              end
                                    endcase
                                end
                            end
                        end else begin
                            rx_cnt <= rx_cnt + 1;
                        end
                    end

                    // no acknowledge yet: send the command again
                    if (!enabled && timer >= RETRY_TIMEOUT) begin
                        timer <= 0;
                        state <= S_INHIBIT;
                    end
                end

                default: state <= S_WAIT;
            endcase
        end
    end

endmodule
