`timescale 1ns / 1ps
// top_board.v
// Basys 3 wrapper around cnn_top.
//
//   sw[15]   : 0 = demo images, 1 = drawing mode (draw with the mouse)                    [NEW]
//   sw[3:0]  : which demo image (0..9). 10..15 shows "E" and the button is ignored.
//   btnC     : classify the selected image or the drawing (debounced, one pulse per press)
//   btnL     : clear the drawing                                                          [NEW]
//   btnU     : reset (also re-enables the mouse if it was unplugged)
//   mouse    : left button draws, right button clears the drawing                         [NEW]
//   7-seg    : left digit = selected image ("d" in drawing mode),
//              right digit = predicted digit ("-" before the first run)
//   led[0]   : busy (CNN running, ~1.5 ms, so it only flickers)
//   led[1]   : done (a prediction is showing)
//   led[2]   : mouse enabled (the mouse acknowledged the start command)                   [NEW]
//   led[3]   : painting (left button held over the canvas)                                [NEW]
//   VGA      : monitor shows the selected image, or the drawing with a cursor, 640x480 @ 60 Hz
//
// Self-contained: includes its own debouncer and 7-segment driver (bottom of this file).

module top_board (
    input  wire        clk,         // 100 MHz, pin W5
    input  wire [15:0] sw,          // all 16 switches; [3:0] image, [15] mode               [CHANGED]
    input  wire        btnC,
    input  wire        btnU,
    input  wire        btnL,        //                                                       [NEW]
    output wire [6:0]  seg,         // active low, seg[0] = a ... seg[6] = g
    output wire        dp,          // active low
    output wire [3:0]  an,          // active low, an[0] = rightmost digit
    output wire [3:0]  led,         //                                                       [CHANGED]
    // VGA port
    output wire [3:0]  vgaRed,
    output wire [3:0]  vgaGreen,
    output wire [3:0]  vgaBlue,
    output wire        Hsync,
    output wire        Vsync,
    // PS/2 mouse (from the board's USB chip)                                                [NEW]
    inout  wire        PS2Clk,
    inout  wire        PS2Data
);

    // ---------------- reset ----------------
    // btnU is asynchronous to clk: pass it through two flip-flops before using it as a reset
    reg [1:0] rst_sync = 2'b11;
    always @(posedge clk) rst_sync <= {rst_sync[0], btnU};
    wire rst = rst_sync[1];

    // ---------------- buttons ----------------
    wire classify;                  // one-cycle pulse per press
    debounce_pulse #(.STABLE_CYCLES(1_000_000)) u_db (   // 10 ms at 100 MHz
        .clk   (clk),
        .rst   (rst),
        .btn   (btnC),
        .pulse (classify)
    );

    wire clear_btn;                 //                                                       [NEW]
    debounce_pulse #(.STABLE_CYCLES(1_000_000)) u_db_clear (
        .clk   (clk),
        .rst   (rst),
        .btn   (btnL),
        .pulse (clear_btn)
    );

    // ---------------- switches ----------------
    reg [15:0] sw_q1, sw_q;         // synchronize the switches too
    always @(posedge clk) begin
        sw_q1 <= sw;
        sw_q  <= sw_q1;
    end
    wire [3:0] img_sel   = sw_q[3:0];
    wire       sel_valid = (img_sel <= 4'd9);
    wire       draw_mode = sw_q[15];                     //                                  [NEW]

    // ---------------- mouse ----------------                                               [NEW]
    wire              mouse_on, pkt_valid, m_left, m_right;
    wire signed [8:0] m_dx, m_dy;

    ps2_mouse u_mouse (
        .clk       (clk),
        .rst       (rst),
        .ps2_clk   (PS2Clk),
        .ps2_data  (PS2Data),
        .enabled   (mouse_on),
        .pkt_valid (pkt_valid),
        .btn_l     (m_left),
        .btn_r     (m_right),
        .dx        (m_dx),
        .dy        (m_dy)
    );

    // ---------------- drawing canvas ----------------                                      [NEW]
    wire [9:0] cur_x;
    wire [8:0] cur_y;
    wire       painting;
    wire [9:0] vga_canvas_addr, cnn_canvas_addr;
    wire [7:0] vga_canvas_data, cnn_canvas_data;

    draw_canvas u_draw (
        .clk       (clk),
        .rst       (rst),
        .pkt_valid (pkt_valid),
        .btn_l     (m_left & draw_mode),     // only draw in drawing mode
        .btn_r     (m_right & draw_mode),
        .dx        (m_dx),
        .dy        (m_dy),
        .clear     (clear_btn),
        .cur_x     (cur_x),
        .cur_y     (cur_y),
        .painting  (painting),
        .vga_raddr (vga_canvas_addr),
        .vga_rdata (vga_canvas_data),
        .cnn_raddr (cnn_canvas_addr),
        .cnn_rdata (cnn_canvas_data)
    );

    // ---------------- the CNN ----------------
    wire       busy, done;
    wire [3:0] digit;

    cnn_top u_cnn (
        .clk          (clk),
        .rst          (rst),
        .start        (classify & ~busy & (draw_mode | sel_valid)),   // ignore presses on 10..15 or while running
        .img_sel      (img_sel),
        .use_canvas   (draw_mode),                                     //                   [NEW]
        .canvas_raddr (cnn_canvas_addr),                               //                   [NEW]
        .canvas_rdata (cnn_canvas_data),                               //                   [NEW]
        .busy         (busy),
        .done         (done),
        .digit        (digit)
    );

    // has a prediction ever finished? (so the right digit shows "-" until then)
    reg have_result;
    always @(posedge clk) begin
        if (rst)       have_result <= 1'b0;
        else if (done) have_result <= 1'b1;
    end

    assign led = {painting, mouse_on, done, busy};

    // ---------------- display ----------------
    // code: 0..9 = that digit, 4'hA = blank, 4'hB = "-", 4'hD = "d", 4'hE = "E"
    wire [3:0] left_code  = draw_mode   ? 4'hD  :
                            sel_valid   ? img_sel : 4'hE;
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

    // ---------------- VGA display ----------------
    vga_display u_vga (
        .clk          (clk),
        .rst          (rst),
        .img_sel      (img_sel),
        .img_valid    (sel_valid),
        .show_canvas  (draw_mode),           //                                              [NEW]
        .canvas_raddr (vga_canvas_addr),     //                                              [NEW]
        .canvas_rdata (vga_canvas_data),     //                                              [NEW]
        .cursor_x     (cur_x),               //                                              [NEW]
        .cursor_y     (cur_y),               //                                              [NEW]
        .vga_r        (vgaRed),
        .vga_g        (vgaGreen),
        .vga_b        (vgaBlue),
        .hsync        (Hsync),
        .vsync        (Vsync)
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
            4'hD: seg = 7'b0100001;     // "d" (drawing mode)                       [NEW]
            4'hE: seg = 7'b0000110;     // "E"
            default: seg = 7'b1111111;  // blank
        endcase
    end
endmodule
