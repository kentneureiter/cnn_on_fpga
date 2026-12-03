`timescale 1ns / 1ps
// fc_layer.v
// Fully connected layer: 1,352 pooled values -> 10 signed 32-bit scores, one per digit.
//   score[o] = bias[o] + sum over k = 0..1351 of pool[k] * W[o*1352 + k]
// Loop order: digit o on the outside, pooled value k on the inside (one accumulator).
// Each finished score is sent to argmax with score_valid high for one cycle.
//
// Same rhythm as conv_layer.v: READ sends the addresses, the memories answer one cycle later,
// MAC uses the answers.
//   Cycles per digit = 1 (INIT) + 1352*2 (READ/MAC) + 1 (SEND) = 2,706.  Total = 27,060.
//
// Memory layouts (must match golden_export.py):
//   pool_ram   : pool_raddr = k = f*169 + r*13 + c     0..1351
//   fc weights : w_addr     = o*1352 + k               0..13519

module fc_layer #(
    parameter W_FILE = "fc_weights.mem",
    parameter B_FILE = "fc_bias.mem"
)(
    input  wire               clk,
    input  wire               rst,
    input  wire               start,          // pulse high for one cycle to begin
    output wire               done,           // stays high once all 10 scores are sent

    // pool_ram read port
    output wire [10:0]        pool_raddr,
    input  wire [7:0]         pool_rdata,     // arrives one cycle after pool_raddr

    // to argmax
    output wire               score_valid,    // high for one cycle per score
    output wire [3:0]         score_idx,      // which digit this score is for
    output wire signed [31:0] score
);

    // ---------------- weights and biases ----------------
    (* rom_style = "block" *) reg signed [7:0] w_rom [0:13519];   // 10 digits x 1352
    reg signed [31:0] b_rom [0:9];
    initial begin
        $readmemh(W_FILE, w_rom);
        $readmemh(B_FILE, b_rom);
    end

    // ---------------- state machine ----------------
    localparam IDLE = 3'd0,
               INIT = 3'd1,
               READ = 3'd2,
               MAC  = 3'd3,
               SEND = 3'd4,
               DONE = 3'd5;

    reg [2:0] state;

    reg [3:0]  o;     // digit          0..9
    reg [10:0] k;     // pooled value   0..1351

    reg signed [31:0] acc;

    // ---------------- addresses ----------------
    wire [13:0] w_addr = o * 14'd1352 + k;
    assign pool_raddr  = k;

    // clocked weight read -> block RAM; arrives in the same cycle as pool_rdata
    reg signed [7:0] w_data;
    always @(posedge clk)
        w_data <= w_rom[w_addr];

    // ---------------- multiply ----------------
    // pooled value is unsigned 0..255; a 0 in front makes it a positive signed number
    wire signed [8:0]  pool_s = {1'b0, pool_rdata};
    wire signed [16:0] prod   = pool_s * w_data;

    // ---------------- outputs ----------------
    assign score_valid = (state == SEND);
    assign score_idx   = o;
    assign score       = acc;
    assign done        = (state == DONE);

    // ---------------- sequencing ----------------
    always @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            o     <= 0;
            k     <= 0;
            acc   <= 0;
        end else begin
            case (state)
                IDLE, DONE: begin
                    if (start) begin
                        o     <= 0;
                        k     <= 0;
                        state <= INIT;
                    end
                end

                INIT: begin
                    acc   <= b_rom[o];          // start from this digit's bias
                    k     <= 0;
                    state <= READ;
                end

                READ: begin
                    // addresses are on the wires; memories answer next cycle
                    state <= MAC;
                end

                MAC: begin
                    acc <= acc + prod;
                    if (k == 11'd1351) begin
                        state <= SEND;          // all 1,352 products added
                    end else begin
                        k     <= k + 1;
                        state <= READ;
                    end
                end

                SEND: begin
                    // score_valid is high this cycle, so argmax sees (o, acc)
                    if (o == 4'd9) begin
                        state <= DONE;          // all 10 digits finished
                    end else begin
                        o     <= o + 1;
                        state <= INIT;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
