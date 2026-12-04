`timescale 1ns / 1ps
// top_board.v
// Basys 3 wrapper around cnn_top.
//
//   sw[3:0]  : which demo image (0..9). 10..15 shows "E" and the button is ignored.
//   btnC     : classify the selected image (debounced, one pulse per press)
//   btnU     : reset
//   7-seg    : left digit = selected image, right digit = predicted digit ("-" before the first run)
//   led[0]   : busy (CNN running, ~1.5 ms, so it only flickers)
//   led[1]   : done (a prediction is showing)
//   VGA      : monitor shows the selected image enlarged, 640x480 @ 60 Hz          [NEW]
//
// Self-contained: includes its own debouncer and 7-segment driver (bottom of this file).

module top_board (
    input  wire       clk,          // 100 MHz, pin W5
    input  wire [3:0] sw,
    input  wire       btnC,
    input  wire       btnU,
    output wire [6:0] seg,          // active low, seg[0] = a ... seg[6] = g
    output wire       dp,           // active low
    output wire [3:0] an,           // active low, an[0] = rightmost digit
    output wire [1:0] led,
    // VGA port                                                                     [NEW]
    output wire [3:0] vgaRed,
    output wire [3:0] vgaGreen,
    output wire [3:0] vgaBlue,
    output wire       Hsync,
    output wire       Vsync
);

    // ---------------- reset ----------------
    // btnU is asynchronous to clk: pass it through two flip-flops before using it as a reset
    reg [1:0] rst_sync = 2'b11;
    always @(posedge clk) rst_sync <= {rst_sync[0], btnU};
    wire rst = rst_sync[1];

    // ---------------- classify button ----------------
    wire classify;                  // one-cycle pulse per press
    debounce_pulse #(.STABLE_CYCLES(1_000_000)) u_db (   // 10 ms at 100 MHz
        .clk   (clk),
        .rst   (rst),
        .btn   (btnC),
        .pulse (classify)
    );

    // ---------------- switches ----------------
    reg [3:0] sw_q1, sw_q;          // synchronize the switches too
    always @(posedge clk) begin
        sw_q1 <= sw;
        sw_q  <= sw_q1;
    end
    wire sel_valid = (sw_q <= 4'd9);

    // ---------------- the CNN ----------------
    wire       busy, done;
    wire [3:0] digit;

    cnn_top u_cnn (
        .clk     (clk),
        .rst     (rst),
        .start   (classify & sel_valid & ~busy),   // ignore presses on 10..15 or while running
        .img_sel (sw_q),
        .busy    (busy),
        .done    (done),
        .digit   (digit)
    );

    // has a prediction ever finished? (so the right digit shows "-" until then)
    reg have_result;
    always @(posedge clk) begin
        if (rst)       have_result <= 1'b0;
        else if (done) have_result <= 1'b1;
    end

    assign led = {done, busy};

    // ---------------- display ----------------
    // code: 0..9 = that digit, 4'hA = blank, 4'hB = "-", 4'hE = "E"
    wire [3:0] left_code  = sel_valid   ? sw_q  : 4'hE;
    wire [3:0] right_code = have_result ? digit : 4'hB;

    sevenseg_4 u_disp (
        .clk  (clk),
        .rst  (rst),
        .d3   (left_code),          // leftmost
        .d2   (4'hA),               // blank
        .d1   (4'hA),               // blank
        .d0   (right_code),         // rightmost
        .seg  (seg),
        .an   (an)
    );
    assign dp = 1'b1;               // decimal points off

    // ---------------- VGA display ----------------                                [NEW]
    // Shows the image the switches select, so you can see what the CNN is classifying.
    vga_display u_vga (
        .clk       (clk),
        .rst       (rst),
        .img_sel   (sw_q),
        .img_valid (sel_valid),
        .vga_r     (vgaRed),
        .vga_g     (vgaGreen),
        .vga_b     (vgaBlue),
        .hsync     (Hsync),
        .vsync     (Vsync)
    );

endmodule


// ============================================================================
// debounce_pulse: 2-flip-flop synchronizer, then the input must stay the same for
// STABLE_CYCLES clocks before it is accepted. Outputs one clock-wide pulse on each press.
// ============================================================================
module debounce_pulse #(
    parameter STABLE_CYCLES = 1_000_000
)(
    input  wire clk,
    input  wire rst,
    input  wire btn,
    output reg  pulse
);
    reg [1:0]  sync;
    reg        stable;
    reg [19:0] count;               // 2^20 > 1,000,000

    always @(posedge clk) begin
        sync <= {sync[0], btn};
        if (rst) begin
            stable <= 1'b0;
            count  <= 0;
            pulse  <= 1'b0;
        end else begin
            pulse <= 1'b0;
            if (sync[1] == stable) begin
                count <= 0;                         // no change: keep waiting
            end else if (count == STABLE_CYCLES - 1) begin
                stable <= sync[1];                  // held long enough: accept it
                count  <= 0;
                if (sync[1]) pulse <= 1'b1;         // rising edge = one press
            end else begin
                count <= count + 1;
            end
        end
    end
endmodule


// ============================================================================
// sevenseg_4: drives the 4-digit display, one digit at a time, fast enough that
// all four look lit. Each digit is on for 2^16 clocks (~0.66 ms), ~380 Hz refresh.
// ============================================================================
module sevenseg_4 (
    input  wire       clk,
    input  wire       rst,
    input  wire [3:0] d3, d2, d1, d0,
    output reg  [6:0] seg,
    output reg  [3:0] an
);
    reg [17:0] refresh;
    always @(posedge clk) begin
        if (rst) refresh <= 0;
        else     refresh <= refresh + 1;
    end

    wire [1:0] which = refresh[17:16];
    reg  [3:0] code;

    always @(*) begin
        case (which)
            2'd0: begin an = 4'b1110; code = d0; end
            2'd1: begin an = 4'b1101; code = d1; end
            2'd2: begin an = 4'b1011; code = d2; end
            default: begin an = 4'b0111; code = d3; end
        endcase
    end

    // active-low segments, bit order {g,f,e,d,c,b,a}
    always @(*) begin
        case (code)
            4'd0: seg = 7'b1000000;
            4'd1: seg = 7'b1111001;
            4'd2: seg = 7'b0100100;
            4'd3: seg = 7'b0110000;
            4'd4: seg = 7'b0011001;
            4'd5: seg = 7'b0010010;
            4'd6: seg = 7'b0000010;
            4'd7: seg = 7'b1111000;
            4'd8: seg = 7'b0000000;
            4'd9: seg = 7'b0010000;
            4'hB: seg = 7'b0111111;     // "-"
            4'hE: seg = 7'b0000110;     // "E"
            default: seg = 7'b1111111;  // blank
        endcase
    end
endmodule
