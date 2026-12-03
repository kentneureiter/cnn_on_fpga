// pool_ram.v
// Pooled values: 8 filters x 13 x 13 = 1,352 bytes.
// Simple dual-port RAM: write port used by pool_layer, read port used by fc_layer.
// Address layout: addr = f*169 + r*13 + c   (same order PyTorch's Flatten uses)
// Both ports are clocked, so Vivado maps this to block RAM. Reads return data one cycle later.

module pool_ram #(
    parameter DEPTH = 1352,
    parameter AW    = 11                      // 2^11 = 2048 >= 1352
)(
    input  wire          clk,
    // write port (pool layer)
    input  wire          we,
    input  wire [AW-1:0] waddr,
    input  wire [7:0]    wdata,
    // read port (FC layer)
    input  wire [AW-1:0] raddr,
    output reg  [7:0]    rdata
);

    (* ram_style = "block" *) reg [7:0] mem [0:DEPTH-1];

    always @(posedge clk) begin
        if (we)
            mem[waddr] <= wdata;
        rdata <= mem[raddr];
    end

endmodule
