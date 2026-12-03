// pool_layer.v
// 2x2 max pooling: 8 feature maps of 26x26 (in fmap_ram) -> 8 maps of 13x13 (in pool_ram).
// Each output = the largest of the 4 values in its 2x2 block.
//
// Same READ / use style as conv_layer.v:
//   READ state puts an address on fmap_raddr, fmap_ram answers one cycle later,
//   CMP state compares that answer with the running max. 4 values per output.
//   Cycles per output = 4*2 (READ/CMP) + 1 (WRITE) = 9.  Total = 1352 * 9 = 12,168 (+1).
//
// Memory layouts (must match golden_export.py):
//   fmap_ram : fmap_raddr = f*676 + (2r+dr)*26 + (2c+dc)    0..5407
//   pool_ram : pool_waddr = f*169 + r*13 + c                0..1351

module pool_layer (
    input  wire        clk,
    input  wire        rst,
    input  wire        start,        // pulse high for one cycle to begin
    output wire        done,         // stays high once all 1,352 outputs are written

    // feature map memory (read port)
    output wire [12:0] fmap_raddr,
    input  wire [7:0]  fmap_rdata,   // arrives one cycle after fmap_raddr

    // pooled memory (write port)
    output wire        pool_we,
    output wire [10:0] pool_waddr,
    output wire [7:0]  pool_wdata
);

    // ---------------- state machine ----------------
    localparam IDLE  = 3'd0,
               READ  = 3'd1,
               CMP   = 3'd2,
               WRITE = 3'd3,
               DONE  = 3'd4;

    reg [2:0] state;

    // loop counters
    reg [2:0] f;      // filter          0..7
    reg [3:0] r;      // pooled row      0..12
    reg [3:0] c;      // pooled column   0..12
    reg       dr;     // row in block    0..1
    reg       dc;     // col in block    0..1

    reg [7:0] max_val;   // running maximum of the current 2x2 block

    // ---------------- addresses (combinational) ----------------
    // {r,1'b0} is r shifted left by one = 2*r, so this is (2r+dr) with no multiplier
    assign fmap_raddr = f * 13'd676 + ({r, 1'b0} + dr) * 13'd26 + ({c, 1'b0} + dc);
    assign pool_waddr = f * 11'd169 + r * 11'd13 + c;

    // ---------------- outputs ----------------
    assign pool_wdata = max_val;
    assign pool_we    = (state == WRITE);
    assign done       = (state == DONE);

    // ---------------- sequencing ----------------
    always @(posedge clk) begin
        if (rst) begin
            state   <= IDLE;
            f <= 0; r <= 0; c <= 0; dr <= 0; dc <= 0;
            max_val <= 0;
        end else begin
            case (state)
                IDLE, DONE: begin
                    if (start) begin
                        f <= 0; r <= 0; c <= 0; dr <= 0; dc <= 0;
                        max_val <= 0;
                        state   <= READ;
                    end
                end

                READ: begin
                    // address is on the wires now; fmap_ram answers next cycle
                    state <= CMP;
                end

                CMP: begin
                    // fmap_rdata is the value addressed in READ; keep it if it's bigger
                    if (fmap_rdata > max_val)
                        max_val <= fmap_rdata;

                    if (dr && dc) begin
                        state <= WRITE;           // all 4 values compared
                    end else begin
                        if (dc) begin             // odometer: (0,0)->(0,1)->(1,0)->(1,1)
                            dc <= 0;
                            dr <= 1;
                        end else begin
                            dc <= 1;
                        end
                        state <= READ;
                    end
                end

                WRITE: begin
                    // pool_we is high this cycle, so pool_ram stores max_val at pool_waddr
                    max_val <= 0;
                    dr <= 0;
                    dc <= 0;
                    if (c == 12) begin
                        c <= 0;
                        if (r == 12) begin
                            r <= 0;
                            if (f == 7) begin
                                state <= DONE;    // all 8 maps pooled
                            end else begin
                                f     <= f + 1;
                                state <= READ;
                            end
                        end else begin
                            r     <= r + 1;
                            state <= READ;
                        end
                    end else begin
                        c     <= c + 1;
                        state <= READ;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
