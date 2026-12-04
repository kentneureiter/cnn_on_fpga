`timescale 1ns / 1ps
// draw_canvas.v
// Turns mouse packets into a cursor position and a 28x28 drawing.
//   - Cursor: x 0..639, y 0..479 (screen pixels), moved by each packet, stopped at the edges.
//   - Canvas: 784 bytes, address = row*28 + col, the same layout as one image in test_images.mem,
//     so the CNN reads it exactly like a demo image.
//   - Brush: while the left button is held over the canvas, paints the 2x2 block of cells at the
//     cursor white (255). Thick strokes look more like the MNIST training digits.
//   - Clear: reset, the clear input (a board button), or pressing the right mouse button
//     writes 0 to all 784 cells (takes 784 cycles, about 8 us).
// The canvas sits on screen exactly where vga_display draws it: 448x448 at (96, 16), 16 screen
// pixels per cell. It has one write port and two read ports (VGA and CNN), both clocked.

module draw_canvas (
    input  wire              clk,
    input  wire              rst,
    input  wire              pkt_valid,
    input  wire              btn_l,
    input  wire              btn_r,
    input  wire signed [8:0] dx,
    input  wire signed [8:0] dy,
    input  wire              clear,          // one-cycle pulse
    output reg  [9:0]        cur_x,
    output reg  [8:0]        cur_y,
    output wire              painting,       // for an LED
    // read port for the VGA display
    input  wire [9:0]        vga_raddr,
    output reg  [7:0]        vga_rdata,
    // read port for the CNN
    input  wire [9:0]        cnn_raddr,
    output reg  [7:0]        cnn_rdata
);

    localparam X0 = 96, Y0 = 16, SIZE = 448;

    // ---------------- cursor ----------------
    // PS/2 "up" is positive, screen y grows downward, so y moves by -dy
    wire signed [11:0] nx = $signed({2'b00, cur_x}) + dx;
    wire signed [11:0] ny = $signed({3'b000, cur_y}) - dy;

    always @(posedge clk) begin
        if (rst) begin
            cur_x <= 10'd320;                  // start in the middle of the screen
            cur_y <= 9'd240;
        end else if (pkt_valid) begin
            cur_x <= (nx < 0) ? 10'd0 : (nx > 639) ? 10'd639 : nx[9:0];
            cur_y <= (ny < 0) ? 9'd0  : (ny > 479) ? 9'd479  : ny[8:0];
        end
    end

    // which canvas cell the cursor is over
    wire       in_canvas = (cur_x >= X0) && (cur_x < X0 + SIZE) && (cur_y >= Y0) && (cur_y < Y0 + SIZE);
    wire [9:0] cx        = cur_x - X0;
    wire [8:0] cy        = cur_y - Y0;
    wire [4:0] col       = cx[8:4];
    wire [4:0] row       = cy[8:4];

    // ---------------- clear ----------------
    reg       btn_r_d;
    reg       clearing;
    reg [9:0] clr_addr;

    always @(posedge clk) begin
        if (rst) begin
            btn_r_d  <= 1'b0;
            clearing <= 1'b1;                  // start with a blank canvas
            clr_addr <= 0;
        end else begin
            btn_r_d <= btn_r;
            if (clear || (btn_r && !btn_r_d)) begin
                clearing <= 1'b1;
                clr_addr <= 0;
            end else if (clearing) begin
                if (clr_addr == 10'd783) clearing <= 1'b0;
                clr_addr <= clr_addr + 1;
            end
        end
    end

    // ---------------- brush ----------------
    // paint one of the 4 cells of the 2x2 block each cycle, cycling 0,1,2,3
    assign painting = btn_l && in_canvas && !clearing;

    reg  [1:0] k;
    always @(posedge clk) k <= rst ? 2'd0 : k + 1;

    wire [4:0] pr     = row + k[1];
    wire [4:0] pc     = col + k[0];
    wire       pr_ok  = (pr <= 5'd27);
    wire       pc_ok  = (pc <= 5'd27);
    wire [9:0] p_addr = pr * 10'd28 + pc;

    // ---------------- canvas memory ----------------
    reg [7:0] mem [0:783];

    wire       we    = clearing || (painting && pr_ok && pc_ok);
    wire [9:0] waddr = clearing ? clr_addr : p_addr;
    wire [7:0] wdata = clearing ? 8'd0     : 8'd255;

    always @(posedge clk) begin
        if (we) mem[waddr] <= wdata;
        vga_rdata <= mem[vga_raddr];
        cnn_rdata <= mem[cnn_raddr];
    end

endmodule
