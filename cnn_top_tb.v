`timescale 1ns / 1ps
// cnn_top_tb.v
// Full-chain test: runs all 10 demo images through the complete CNN and checks each
// prediction against params.txt (the Python integer model).
// Images 3 and 5 are the model's own mistakes (3 -> 8, 5 -> 6); the hardware must reproduce them.
// Needs every design source and .mem file. Simulated time is about 15 ms, so use Run All
// (this one takes longer in real time than the single-layer testbenches).

module cnn_top_tb;

    reg clk = 0;
    always #5 clk = ~clk;                       // 100 MHz

    reg       rst   = 1;
    reg       start = 0;
    reg [3:0] img_sel = 0;

    wire       busy, done;
    wire [3:0] digit;

    cnn_top uut (
        .clk     (clk),
        .rst     (rst),
        .start   (start),
        .img_sel (img_sel),
        .busy    (busy),
        .done    (done),
        .digit   (digit)
    );

    // expected predictions from params.txt (what the model predicts, not the true label)
    reg [3:0] expected [0:9];
    initial begin
        expected[0] = 0; expected[1] = 1; expected[2] = 2; expected[3] = 8; expected[4] = 4;
        expected[5] = 6; expected[6] = 6; expected[7] = 7; expected[8] = 8; expected[9] = 9;
    end

    integer img, cycles, errors;

    initial begin
        errors = 0;
        repeat (3) @(posedge clk);
        rst <= 0;
        @(posedge clk);

        for (img = 0; img < 10; img = img + 1) begin
            img_sel <= img;
            start   <= 1;
            @(posedge clk);
            start   <= 0;

            cycles = 1;
            @(posedge clk);                    // controller leaves DONE/IDLE on this edge
            cycles = 2;
            while (!done) begin
                @(posedge clk);
                cycles = cycles + 1;
            end

            $display("Image %0d: predicted %0d, expected %0d, true label %0d  (%0d cycles)  %s",
                     img, digit, expected[img], img, cycles,
                     (digit === expected[img]) ? "ok" : "<-- MISMATCH");
            if (digit !== expected[img]) errors = errors + 1;
        end

        if (errors == 0)
            $display("PASS: all 10 predictions match the Python integer model");
        else
            $display("FAIL: %0d of 10 predictions differ", errors);

        $finish;
    end

endmodule
