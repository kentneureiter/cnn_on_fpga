`timescale 1ns / 1ps
// cnn_top.v
// The whole CNN in one module:
//   image_rom -> conv_layer -> fmap_ram -> pool_layer -> pool_ram -> fc_layer -> argmax
// A small controller starts each layer when the previous one finishes.
//
// Use: set img_sel (0..9), pulse start for one cycle, wait for done, read digit.
// With use_canvas = 1 the input image comes from the mouse-drawn canvas instead of the demo images.  [NEW]
// digit holds the last prediction until the next one finishes. busy is high while running.
// Total about 147,000 cycles (~1.5 ms at 100 MHz) per image.

module cnn_top (
    input  wire       clk,
    input  wire       rst,
    input  wire       start,        // one-cycle pulse: classify the selected image
    input  wire [3:0] img_sel,      // which demo image (0..9)
    input  wire       use_canvas,   // 1 = classify the drawing instead                             [NEW]
    output wire [9:0] canvas_raddr, // canvas read port (address = row*28 + col)                    [NEW]
    input  wire [7:0] canvas_rdata, // arrives one cycle after canvas_raddr, like the image ROM     [NEW]
    output wire       busy,
    output wire       done,         // high once a prediction is ready; stays high until the next start
    output reg  [3:0] digit         // predicted digit (held)
);

    // ---------------- controller ----------------
    // Each layer gets its own START state that pulses its start input for exactly one cycle.
    // The WAIT state that follows only looks at done one cycle later, after the layer has
    // dropped the done flag left over from its previous run.
    localparam S_IDLE       = 3'd0,
               S_START_CONV = 3'd1,
               S_WAIT_CONV  = 3'd2,
               S_START_POOL = 3'd3,
               S_WAIT_POOL  = 3'd4,
               S_START_FC   = 3'd5,
               S_WAIT_FC    = 3'd6,
               S_DONE       = 3'd7;

    reg [2:0] state;
    reg [3:0] img_q;                // img_sel latched at start, so moving a switch mid-run is harmless
    reg       canvas_q;             // use_canvas latched at start                                  [NEW]

    wire conv_start = (state == S_START_CONV);
    wire pool_start = (state == S_START_POOL);
    wire fc_start   = (state == S_START_FC);

    wire conv_done, pool_done, fc_done;
    wire [3:0] am_digit;

    assign busy = (state != S_IDLE) && (state != S_DONE);
    assign done = (state == S_DONE);

    always @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            img_q    <= 4'd0;
            canvas_q <= 1'b0;
            digit    <= 4'd0;
        end else begin
            case (state)
                S_IDLE, S_DONE: begin
                    if (start) begin
                        img_q    <= img_sel;
                        canvas_q <= use_canvas;
                        state    <= S_START_CONV;
                    end
                end
                S_START_CONV: state <= S_WAIT_CONV;
                S_WAIT_CONV:  if (conv_done) state <= S_START_POOL;
                S_START_POOL: state <= S_WAIT_POOL;
                S_WAIT_POOL:  if (pool_done) state <= S_START_FC;
                S_START_FC:   state <= S_WAIT_FC;
                S_WAIT_FC: begin
                    if (fc_done) begin
                        digit <= am_digit;      // argmax has seen all 10 scores by now
                        state <= S_DONE;
                    end
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    // ---------------- image ROM ----------------
    wire [9:0] pix_addr;
    wire [7:0] rom_data;

    image_rom rom (
        .clk  (clk),
        .addr (img_q * 13'd784 + pix_addr),   // image offset added here (design choice B)
        .data (rom_data)
    );

    // input select: demo image or drawing. Both memories answer one cycle later,     [NEW]
    // so the conv layer's timing is the same either way.
    assign canvas_raddr = pix_addr;
    wire [7:0] pix_data = canvas_q ? canvas_rdata : rom_data;

    // ---------------- conv layer -> fmap_ram ----------------
    wire        fmap_we;
    wire [12:0] fmap_waddr;
    wire [7:0]  fmap_wdata;
    wire [12:0] fmap_raddr;
    wire [7:0]  fmap_rdata;

    conv_layer #(.S(9)) conv (
        .clk       (clk),
        .rst       (rst),
        .start     (conv_start),
        .done      (conv_done),
        .pix_addr  (pix_addr),
        .pix_data  (pix_data),
        .fmap_we   (fmap_we),
        .fmap_addr (fmap_waddr),
        .fmap_data (fmap_wdata)
    );

    fmap_ram fmap (
        .clk   (clk),
        .we    (fmap_we),
        .waddr (fmap_waddr),
        .wdata (fmap_wdata),
        .raddr (fmap_raddr),
        .rdata (fmap_rdata)
    );

    // ---------------- pool layer -> pool_ram ----------------
    wire        pool_we;
    wire [10:0] pool_waddr;
    wire [7:0]  pool_wdata;
    wire [10:0] pool_raddr;
    wire [7:0]  pool_rdata;

    pool_layer pool (
        .clk        (clk),
        .rst        (rst),
        .start      (pool_start),
        .done       (pool_done),
        .fmap_raddr (fmap_raddr),
        .fmap_rdata (fmap_rdata),
        .pool_we    (pool_we),
        .pool_waddr (pool_waddr),
        .pool_wdata (pool_wdata)
    );

    pool_ram pram (
        .clk   (clk),
        .we    (pool_we),
        .waddr (pool_waddr),
        .wdata (pool_wdata),
        .raddr (pool_raddr),
        .rdata (pool_rdata)
    );

    // ---------------- FC layer -> argmax ----------------
    wire               score_valid;
    wire [3:0]         score_idx;
    wire signed [31:0] score;

    fc_layer fc (
        .clk         (clk),
        .rst         (rst),
        .start       (fc_start),
        .done        (fc_done),
        .pool_raddr  (pool_raddr),
        .pool_rdata  (pool_rdata),
        .score_valid (score_valid),
        .score_idx   (score_idx),
        .score       (score)
    );

    argmax am (
        .clk         (clk),
        .rst         (rst),
        .clear       (fc_start),
        .score_valid (score_valid),
        .score_idx   (score_idx),
        .score       (score),
        .digit       (am_digit)
    );

endmodule
