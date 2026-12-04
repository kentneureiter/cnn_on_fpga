`timescale 1ns / 1ps
// vga_display.v
// 640x480 @ 60 Hz VGA output for the Basys 3 (12-bit color: 4 bits each of red, green, blue).
// Draws the selected 28x28 demo image in the middle of the screen, each pixel enlarged to a
// 16x16 block (448x448 on screen), in grayscale, with a thin blue border.
//
// Timing: the standard 640x480 mode needs a 25 MHz pixel clock. Instead of making a second
// clock, everything runs on the 100 MHz clock and a pixel "enable" pulses every 4th cycle.
//
//   horizontal: 640 visible + 16 front porch + 96 sync + 48 back porch = 800 pixels per line
//   vertical  : 480 visible + 10 front porch +  2 sync + 33 back porch = 525 lines per frame
//   25 MHz / (800 * 525) = 59.5 frames per second. Both sync pulses are active low.
//
// This module has its OWN copy of the image ROM, so it never interferes with the CNN's reads.
//
// Drawing mode (show_canvas = 1)                                                              [NEW]
//   - draws the mouse canvas instead of the demo image (read through canvas_raddr / canvas_rdata)
//   - a faint guide box marks the middle 20x20 cells, where MNIST digits sit: draw inside it
//   - a red crosshair shows the mouse cursor

module vga_display #(
    parameter INIT_FILE = "test_images.mem"
)(
    input  wire       clk,          // 100 MHz
    input  wire       rst,
    input  wire [3:0] img_sel,      // which demo image to show
    input  wire       img_valid,    // 0 when the switches are set to 10..15 (draw an empty canvas)
    input  wire       show_canvas,  // 1 = drawing mode                                            [NEW]
    output wire [9:0] canvas_raddr, // canvas cell for this screen position                        [NEW]
    input  wire [7:0] canvas_rdata, //                                                             [NEW]
    input  wire [9:0] cursor_x,     // mouse cursor, screen pixels                                 [NEW]
    input  wire [8:0] cursor_y,     //                                                             [NEW]
    output reg  [3:0] vga_r,
    output reg  [3:0] vga_g,
    output reg  [3:0] vga_b,
    output reg        hsync,
    output reg        vsync
);

    // ---------------- 25 MHz pixel enable ----------------
    reg [1:0] div;
    always @(posedge clk) begin
        if (rst) div <= 0;
        else     div <= div + 1;
    end
    wire pix_en = (div == 2'd3);

    // ---------------- position counters ----------------
    localparam H_VIS = 640, H_FP = 16, H_SYNC = 96, H_BP = 48, H_TOTAL = 800;
    localparam V_VIS = 480, V_FP = 10, V_SYNC = 2,  V_BP = 33, V_TOTAL = 525;

    reg [9:0] h;    // 0..799
    reg [9:0] v;    // 0..524

    always @(posedge clk) begin
        if (rst) begin
            h <= 0;
            v <= 0;
        end else if (pix_en) begin
            if (h == H_TOTAL - 1) begin
                h <= 0;
                v <= (v == V_TOTAL - 1) ? 10'd0 : v + 1;
            end else begin
                h <= h + 1;
            end
        end
    end

    // ---------------- where is (h, v)? ----------------
    localparam X0 = 96;             // canvas left edge   (640 - 448) / 2
    localparam Y0 = 16;             // canvas top edge    (480 - 448) / 2
    localparam SIZE = 448;          // 28 pixels x 16

    wire visible   = (h < H_VIS) && (v < V_VIS);
    wire in_canvas = (h >= X0) && (h < X0 + SIZE) && (v >= Y0) && (v < Y0 + SIZE);
    wire in_border = (h >= X0 - 2) && (h < X0 + SIZE + 2) &&
                     (v >= Y0 - 2) && (v < Y0 + SIZE + 2) && !in_canvas;

    // which image pixel this screen position belongs to: divide by 16 = drop the low 4 bits
    wire [9:0] hx  = h - X0;
    wire [9:0] vy  = v - Y0;
    wire [4:0] col = hx[8:4];       // 0..27
    wire [4:0] row = vy[8:4];       // 0..27

    // ---------------- image ROM (the display's own copy) ----------------
    wire [12:0] rom_addr = img_sel * 13'd784 + row * 13'd28 + col;
    wire [7:0]  pixel;

    image_rom #(.INIT_FILE(INIT_FILE)) rom (
        .clk  (clk),
        .addr (rom_addr),
        .data (pixel)               // ready one 100 MHz cycle later, well before the next pixel
    );

    // ---------------- drawing mode extras ----------------                                    [NEW]
    assign canvas_raddr = row * 10'd28 + col;              // same cell lookup as the ROM

    wire [7:0] shade = show_canvas ? canvas_rdata : pixel;

    // guide box around cells 4..23 (the middle 20x20), drawn only on dark cells
    localparam G0 = 4 * 16, G1 = 24 * 16;                  // 64 and 384 pixels into the canvas
    wire on_guide = show_canvas && in_canvas && (shade[7:4] == 4'd0) &&
                    ((((hx == G0) || (hx == G1 - 1)) && (vy >= G0) && (vy < G1)) ||
                     (((vy == G0) || (vy == G1 - 1)) && (hx >= G0) && (hx < G1)));

    // red crosshair: 3 pixels thick, 15 pixels across, centered on the cursor
    wire signed [11:0] ddx = $signed({2'b00, h}) - $signed({2'b00, cursor_x});
    wire signed [11:0] ddy = $signed({2'b00, v}) - $signed({3'b000, cursor_y});
    wire on_cursor = show_canvas &&
                     (((ddx >= -1) && (ddx <= 1) && (ddy >= -7) && (ddy <= 7)) ||
                      ((ddy >= -1) && (ddy <= 1) && (ddx >= -7) && (ddx <= 7)));

    // ---------------- outputs (registered once per pixel) ----------------
    // The counters change on a pix_en edge; the ROM answers one cycle later; the next pix_en
    // (4 cycles later) registers the color together with the sync signals for that same (h, v).
    always @(posedge clk) begin
        if (rst) begin
            hsync <= 1'b1;
            vsync <= 1'b1;
            {vga_r, vga_g, vga_b} <= 12'h000;
        end else if (pix_en) begin
            hsync <= ~((h >= H_VIS + H_FP) && (h < H_VIS + H_FP + H_SYNC));
            vsync <= ~((v >= V_VIS + V_FP) && (v < V_VIS + V_FP + V_SYNC));

            if (!visible) begin
                {vga_r, vga_g, vga_b} <= 12'h000;                   // must be black outside the visible area
            end else if (on_cursor) begin
                {vga_r, vga_g, vga_b} <= 12'hF00;                   // red cursor on top              [NEW]
            end else if (on_guide) begin
                {vga_r, vga_g, vga_b} <= 12'h333;                   // faint guide box                [NEW]
            end else if (in_canvas) begin
                if (img_valid || show_canvas)
                    {vga_r, vga_g, vga_b} <= {3{shade[7:4]}};       // gray: same level on R, G, B
                else
                    {vga_r, vga_g, vga_b} <= 12'h000;
            end else if (in_border) begin
                {vga_r, vga_g, vga_b} <= 12'h04F;                   // blue border
            end else begin
                {vga_r, vga_g, vga_b} <= 12'h111;                   // dark gray background
            end
        end
    end

endmodule
