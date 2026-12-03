`timescale 1ns / 1ps
// argmax.v
// Keeps the index of the largest score seen since the last clear.
// Replaces the best only on a STRICTLY greater score, so a tie keeps the lower digit
// (the same rule as numpy's argmax in the Python golden model).

module argmax (
    input  wire               clk,
    input  wire               rst,
    input  wire               clear,          // connect to the FC layer's start pulse
    input  wire               score_valid,
    input  wire [3:0]         score_idx,
    input  wire signed [31:0] score,
    output reg  [3:0]         digit
);

    reg signed [31:0] best;

    always @(posedge clk) begin
        if (rst || clear) begin
            best  <= 32'sh80000000;            // most negative 32-bit number: any real score beats it
            digit <= 4'd0;
        end else if (score_valid && (score > best)) begin
            best  <= score;
            digit <= score_idx;
        end
    end

endmodule
