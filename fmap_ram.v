// fmap_ram.v
// Feature map memory: holds the conv layer's output (8 filters x 26 x 26 = 5,408 bytes).
// Simple dual-port RAM: one write port (used by the conv layer), one read port (used by the pooling layer).
// Address layout: addr = f*676 + r*26 + c
// Both ports are clocked, so Vivado maps this to block RAM. Reads return data one cycle later.

module fmap_ram #(
    parameter DEPTH = 5408,
    parameter AW    = 13                      // 2^13 = 8192 >= 5408
)(
    input  wire          clk,
    // write port (conv layer)
    input  wire          we,
    input  wire [AW-1:0] waddr,
    input  wire [7:0]    wdata,
    // read port (pooling layer)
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
