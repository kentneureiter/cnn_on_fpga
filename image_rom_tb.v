// image_rom_tb.v
// Reads every pixel of all 10 demo images and prints each one as ASCII art in the Tcl console.
// '#' = bright pixel (stroke), '.' = dark pixel (background).
// If the addressing and the .mem file are right, you will see the digits 0 through 9.

`timescale 1ns / 1ps

module image_rom_tb;

    reg         clk = 0;
    always #5 clk = ~clk;                     // 100 MHz clock

    reg  [12:0] addr = 0;
    wire [7:0]  data;

    image_rom uut (
        .clk  (clk),
        .addr (addr),
        .data (data)
    );

    integer img, r, c;

    initial begin
        for (img = 0; img < 10; img = img + 1) begin
            $display("Image %0d:", img);
            for (r = 0; r < 28; r = r + 1) begin
                for (c = 0; c < 28; c = c + 1) begin
                    addr = img * 784 + r * 28 + c;   // apply the address
                    @(posedge clk);                  // ROM latches mem[addr] on this edge
                    #1;                              // data is valid just after the edge
                    $write("%s", (data > 128) ? "#" : ".");
                end
                $write("\n");
            end
        end
        $finish;
    end

endmodule
