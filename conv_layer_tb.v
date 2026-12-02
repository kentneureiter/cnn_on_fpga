// conv_layer_tb.v
// Runs the conv layer on demo image 0 and checks every one of the 5,408 outputs
// against golden_conv_out.mem from the Python reference model.
// Needs these files in the project: test_images.mem, conv1_weights.mem, conv1_bias.mem (design sources)
//                                  golden_conv_out.mem (simulation source)
// Simulated time is about 1.1 ms, so use Run All.

`timescale 1ns / 1ps

module conv_layer_tb;

    reg clk = 0;
    always #5 clk = ~clk;                       // 100 MHz

    reg rst   = 1;
    reg start = 0;
    reg [3:0] img_sel = 0;                      // which demo image (golden file is for image 0)

    wire        done;
    wire [9:0]  pix_addr;
    wire [7:0]  pix_data;
    wire        fmap_we;
    wire [12:0] fmap_addr;
    wire [7:0]  fmap_data;
    wire [7:0]  unused_rdata;

    // image ROM: the top level adds the image offset (design choice B)
    image_rom rom (
        .clk  (clk),
        .addr (img_sel * 13'd784 + pix_addr),
        .data (pix_data)
    );

    conv_layer #(.S(9)) uut (
        .clk       (clk),
        .rst       (rst),
        .start     (start),
        .done      (done),
        .pix_addr  (pix_addr),
        .pix_data  (pix_data),
        .fmap_we   (fmap_we),
        .fmap_addr (fmap_addr),
        .fmap_data (fmap_data)
    );

    fmap_ram fmap (
        .clk   (clk),
        .we    (fmap_we),
        .waddr (fmap_addr),
        .wdata (fmap_data),
        .raddr (13'd0),
        .rdata (unused_rdata)
    );

    // golden reference
    reg [7:0] golden [0:5407];
    initial $readmemh("golden_conv_out.mem", golden);

    integer cycles, i, errors, shown;

    initial begin
        // reset for a few cycles
        repeat (3) @(posedge clk);
        rst <= 0;
        @(posedge clk);

        // one-cycle start pulse
        start <= 1;
        @(posedge clk);
        start <= 0;

        // count cycles until done
        cycles = 1;
        while (!done) begin
            @(posedge clk);
            cycles = cycles + 1;
        end
        $display("Conv layer finished in %0d cycles (%0.3f ms at 100 MHz)", cycles, cycles * 10.0 / 1.0e6);

        // save the result so it can also be compared in Python
        $writememh("conv_out_sim.mem", fmap.mem);

        // compare every output against the golden model
        errors = 0;
        shown  = 0;
        for (i = 0; i < 5408; i = i + 1) begin
            if (fmap.mem[i] !== golden[i]) begin
                errors = errors + 1;
                if (shown < 10) begin
                    $display("MISMATCH addr %0d (filter %0d, row %0d, col %0d): hw = %0d, golden = %0d",
                             i, i / 676, (i % 676) / 26, i % 26, fmap.mem[i], golden[i]);
                    shown = shown + 1;
                end
            end
        end

        if (errors == 0)
            $display("PASS: all 5408 conv outputs match the golden model");
        else
            $display("FAIL: %0d of 5408 outputs differ", errors);

        $finish;
    end

endmodule
