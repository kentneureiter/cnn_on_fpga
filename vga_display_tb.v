`timescale 1ns / 1ps
// vga_display_tb.v
// Simulates the VGA output and saves one frame as frame.ppm (an image file) in the simulation folder:
//   <project>.sim/sim_1/behav/xsim/frame.ppm
// Open it with GIMP, IrfanView, or an online PPM viewer: you should see demo image 3
// (a handwritten 3) enlarged in the middle of the screen with a blue border.
// Also checks the sync timing: 800 pixels per line, 525 lines per frame, 96-pixel hsync, 2-line vsync.
// Simulated time is about 34 ms, so use Run All. Expect it to take a few minutes in Vivado.

module vga_display_tb;

    reg clk = 0;
    always #5 clk = ~clk;                        // 100 MHz

    reg rst = 1;
    wire [3:0] r, g, b;
    wire hs, vs;

    vga_display uut (
        .clk       (clk),
        .rst       (rst),
        .img_sel   (4'd3),
        .img_valid (1'b1),
        .vga_r     (r),
        .vga_g     (g),
        .vga_b     (b),
        .hsync     (hs),
        .vsync     (vs)
    );

    // ---------------- capture one frame ----------------
    // On each pixel-enable edge the module registers the color for the position its counters
    // held at that edge. So the color on the outputs at the NEXT pixel-enable edge belongs to the
    // position remembered from the previous one.
    reg [11:0] frame [0:640*480-1];
    reg [9:0]  prev_h, prev_v;
    reg        prev_ok = 0;
    reg        capture = 0;
    integer    n_pix = 0;

    always @(posedge clk) begin
        if (!rst && uut.pix_en) begin
            if (capture && prev_ok && prev_h < 640 && prev_v < 480) begin
                frame[prev_v * 640 + prev_h] <= {r, g, b};
                n_pix <= n_pix + 1;
            end
            prev_h  <= uut.h;
            prev_v  <= uut.v;
            prev_ok <= 1'b1;
        end
    end

    // ---------------- sync timing checks ----------------
    integer t0, t1, t2, errors, f, i;

    initial begin
        errors = 0;
        repeat (3) @(posedge clk);
        rst <= 0;

        // hsync: period 800 pixels = 3,200 clocks, low for 96 pixels = 384 clocks
        @(negedge hs); t0 = $time;
        @(posedge hs); t1 = $time;
        @(negedge hs); t2 = $time;
        $display("hsync: period %0d clocks (expect 3200), low for %0d clocks (expect 384)",
                 (t2 - t0) / 10, (t1 - t0) / 10);
        if ((t2 - t0) / 10 != 3200 || (t1 - t0) / 10 != 384) errors = errors + 1;

        // vsync: period 525 lines = 1,680,000 clocks, low for 2 lines = 6,400 clocks
        @(negedge vs); t0 = $time;
        @(posedge vs); t1 = $time;
        capture = 1;                             // record the frame that follows this vsync
        @(negedge vs); t2 = $time;
        capture = 0;
        $display("vsync: period %0d clocks (expect 1680000), low for %0d clocks (expect 6400)",
                 (t2 - t0) / 10, (t1 - t0) / 10);
        if ((t2 - t0) / 10 != 1680000 || (t1 - t0) / 10 != 6400) errors = errors + 1;

        // write the captured frame as a PPM image (text format, 4-bit color levels 0..15)
        f = $fopen("frame.ppm", "w");
        $fwrite(f, "P3\n640 480\n15\n");
        for (i = 0; i < 640 * 480; i = i + 1)
            $fwrite(f, "%0d %0d %0d\n", frame[i][11:8], frame[i][7:4], frame[i][3:0]);
        $fclose(f);
        $display("Wrote frame.ppm (%0d visible pixels captured, expect 307200)", n_pix);
        if (n_pix != 307200) errors = errors + 1;

        if (errors == 0) $display("PASS: VGA timing correct, frame saved to frame.ppm");
        else             $display("FAIL: %0d checks failed", errors);
        $finish;
    end

endmodule
