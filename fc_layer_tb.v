`timescale 1ns / 1ps
// fc_layer_tb.v
// Tests the FC layer and argmax WITHOUT the conv or pool layers:
// pool_ram is preloaded with golden_pool_out.mem (the pooled values for demo image 0),
// and the 10 scores are compared against golden_scores.mem. Argmax should output 0.
// Needs: fc_weights.mem, fc_bias.mem (design sources), golden_pool_out.mem, golden_scores.mem (sim sources).
// Simulated time is about 0.27 ms, so use Run All.

module fc_layer_tb;

    reg clk = 0;
    always #5 clk = ~clk;                      // 100 MHz

    reg rst   = 1;
    reg start = 0;

    wire               done;
    wire [10:0]        pool_raddr;
    wire [7:0]         pool_rdata;
    wire               score_valid;
    wire [3:0]         score_idx;
    wire signed [31:0] score;
    wire [3:0]         digit;

    pool_ram pool (
        .clk   (clk),
        .we    (1'b0),
        .waddr (11'd0),
        .wdata (8'd0),
        .raddr (pool_raddr),
        .rdata (pool_rdata)
    );

    fc_layer uut (
        .clk         (clk),
        .rst         (rst),
        .start       (start),
        .done        (done),
        .pool_raddr  (pool_raddr),
        .pool_rdata  (pool_rdata),
        .score_valid (score_valid),
        .score_idx   (score_idx),
        .score       (score)
    );

    argmax am (
        .clk         (clk),
        .rst         (rst),
        .clear       (start),
        .score_valid (score_valid),
        .score_idx   (score_idx),
        .score       (score),
        .digit       (digit)
    );

    // preload the pooled values and the expected scores
    reg signed [31:0] golden [0:9];
    initial begin
        $readmemh("golden_pool_out.mem", pool.mem);
        $readmemh("golden_scores.mem",   golden);
    end

    // capture each score as it is sent
    reg signed [31:0] hw_score [0:9];
    integer n_scores = 0;
    always @(posedge clk) begin
        if (score_valid) begin
            hw_score[score_idx] <= score;
            n_scores            <= n_scores + 1;
        end
    end

    integer cycles, i, errors, best_i;

    initial begin
        repeat (3) @(posedge clk);
        rst <= 0;
        @(posedge clk);

        start <= 1;
        @(posedge clk);
        start <= 0;

        cycles = 1;
        while (!done) begin
            @(posedge clk);
            cycles = cycles + 1;
        end
        @(posedge clk);                         // let the last capture and argmax update settle

        $display("FC layer finished in %0d cycles (%0.3f ms at 100 MHz), %0d scores sent",
                 cycles, cycles * 10.0 / 1.0e6, n_scores);

        // compare scores, and find the expected winner (first index wins a tie)
        errors = 0;
        best_i = 0;
        for (i = 0; i < 10; i = i + 1) begin
            $display("  digit %0d: hw = %0d, golden = %0d %s",
                     i, hw_score[i], golden[i], (hw_score[i] === golden[i]) ? "" : "<-- MISMATCH");
            if (hw_score[i] !== golden[i]) errors = errors + 1;
            if (golden[i] > golden[best_i]) best_i = i;
        end

        $display("Predicted digit: %0d (expected %0d)", digit, best_i);
        if (digit !== best_i) errors = errors + 1;

        if (errors == 0 && n_scores == 10)
            $display("PASS: all 10 scores and the predicted digit match the golden model");
        else
            $display("FAIL: %0d problems found", errors);

        $finish;
    end

endmodule
