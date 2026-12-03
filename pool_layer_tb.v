// pool_layer_tb.v
// Tests pool_layer on its own (no conv layer needed), for all 10 demo images:
//   1. preload fmap_ram with the golden conv output for image k
//   2. pulse start, wait for done, count cycles
//   3. compare all 1,352 pool_ram words with the golden pool output for image k
// Needs these simulation sources: golden_conv_out_0..9.mem, golden_pool_out_0..9.mem
// Simulated time is about 1.2 ms total, so use Run All.

`timescale 1ns / 1ps

module pool_layer_tb;

    reg clk = 0;
    always #5 clk = ~clk;                       // 100 MHz

    reg rst   = 1;
    reg start = 0;

    wire        done;
    wire [12:0] fmap_raddr;
    wire [7:0]  fmap_rdata;
    wire        pool_we;
    wire [10:0] pool_waddr;
    wire [7:0]  pool_wdata;
    wire [7:0]  unused_rdata;

    // fmap_ram: only its read port is used here (the testbench fills it directly)
    fmap_ram fmap (
        .clk   (clk),
        .we    (1'b0),
        .waddr (13'd0),
        .wdata (8'd0),
        .raddr (fmap_raddr),
        .rdata (fmap_rdata)
    );

    pool_layer uut (
        .clk        (clk),
        .rst        (rst),
        .start      (start),
        .done       (done),
        .fmap_raddr (fmap_raddr),
        .fmap_rdata (fmap_rdata),
        .pool_we    (pool_we),
        .pool_waddr (pool_waddr),
        .pool_wdata (pool_wdata)
    );

    pool_ram pool (
        .clk   (clk),
        .we    (pool_we),
        .waddr (pool_waddr),
        .wdata (pool_wdata),
        .raddr (11'd0),
        .rdata (unused_rdata)
    );

    reg [7:0] golden [0:1351];
    reg [8*40-1:0] fname;                       // room for a 40-character file name

    integer img, cycles, i, errors, shown, total_errors;

    initial begin
        total_errors = 0;

        repeat (3) @(posedge clk);
        rst <= 0;
        @(posedge clk);

        for (img = 0; img < 10; img = img + 1) begin
            // load this image's conv output and expected pool output
            $sformat(fname, "golden_conv_out_%0d.mem", img);
            $readmemh(fname, fmap.mem);
            $sformat(fname, "golden_pool_out_%0d.mem", img);
            $readmemh(fname, golden);

            // clear pool_ram so a stale value from the last image can't fake a pass
            for (i = 0; i < 1352; i = i + 1)
                pool.mem[i] = 8'hXX;

            // one-cycle start pulse
            start <= 1;
            @(posedge clk);
            start <= 0;

            // count cycles until done
            cycles = 1;
            @(posedge clk);
            while (!done) begin
                @(posedge clk);
                cycles = cycles + 1;
            end

            // compare every output
            errors = 0;
            shown  = 0;
            for (i = 0; i < 1352; i = i + 1) begin
                if (pool.mem[i] !== golden[i]) begin
                    errors = errors + 1;
                    if (shown < 10) begin
                        $display("  MISMATCH addr %0d (filter %0d, row %0d, col %0d): hw = %0d, golden = %0d",
                                 i, i / 169, (i % 169) / 13, i % 13, pool.mem[i], golden[i]);
                        shown = shown + 1;
                    end
                end
            end

            if (errors == 0)
                $display("Image %0d: PASS  all 1352 pool outputs match  (%0d cycles)", img, cycles);
            else
                $display("Image %0d: FAIL  %0d of 1352 outputs differ  (%0d cycles)", img, errors, cycles);
            total_errors = total_errors + errors;

            if (img == 0)
                $writememh("pool_out_sim.mem", pool.mem);   // image 0 result, for comparing in Python
        end

        if (total_errors == 0)
            $display("PASS: pool layer matches the golden model on all 10 images");
        else
            $display("FAIL: %0d total mismatches", total_errors);

        $finish;
    end

endmodule
