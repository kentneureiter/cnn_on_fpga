`timescale 1ns / 1ps
// top_board_tb.v
// Board-level check: presses the classify button for several switch settings and reads
// the 7-segment outputs back as digits. The debounce time is shortened to 50 cycles so
// the simulation is quick (the real design uses 1,000,000 = 10 ms).
// Needs every design source and .mem file. Use Run All (about 8 ms of simulated time).

module top_board_tb;

    reg clk = 0;
    always #5 clk = ~clk;

    reg  [15:0] sw  = 0;
    reg        btnC = 0;
    reg        btnU = 1;
    wire [6:0] seg;
    wire       dp;
    wire [3:0] an;
    wire [3:0] led;
    wire       PS2Clk, PS2Data;
    pullup (PS2Clk);                           // no mouse attached: lines idle high
    pullup (PS2Data);

    top_board uut (.clk(clk), .sw(sw), .btnC(btnC), .btnU(btnU),
                   .seg(seg), .dp(dp), .an(an), .led(led),
                   .btnL(1'b0), .PS2Clk(PS2Clk), .PS2Data(PS2Data));
    defparam uut.u_db.STABLE_CYCLES = 50;        // shorter debounce for simulation only

    // turn a segment pattern back into a character
    function [7:0] seg2chr(input [6:0] s);
        case (s)
            7'b1000000: seg2chr = "0";  7'b1111001: seg2chr = "1";
            7'b0100100: seg2chr = "2";  7'b0110000: seg2chr = "3";
            7'b0011001: seg2chr = "4";  7'b0010010: seg2chr = "5";
            7'b0000010: seg2chr = "6";  7'b1111000: seg2chr = "7";
            7'b0000000: seg2chr = "8";  7'b0010000: seg2chr = "9";
            7'b0111111: seg2chr = "-";  7'b0000110: seg2chr = "E";
            7'b1111111: seg2chr = " ";
            default:    seg2chr = "?";
        endcase
    endfunction

    // the driver shows one digit at a time; wait until the wanted one is lit and read it
    task read_digit(input [3:0] an_pattern, output [7:0] ch);
        begin
            @(posedge clk);
            while (an !== an_pattern) @(posedge clk);
            #1 ch = seg2chr(seg);
        end
    endtask

    task press_classify;
        begin
            btnC = 1;
            repeat (200) @(posedge clk);      // longer than the debounce time
            btnC = 0;
            repeat (200) @(posedge clk);
        end
    endtask

    reg [7:0] left_c, right_c;
    reg [3:0] expected [0:9];
    integer k, errors;

    initial begin
        expected[0]=0; expected[1]=1; expected[2]=2; expected[3]=8; expected[4]=4;
        expected[5]=6; expected[6]=6; expected[7]=7; expected[8]=8; expected[9]=9;
        errors = 0;

        repeat (5) @(posedge clk);
        btnU = 0;                              // release reset
        repeat (5) @(posedge clk);

        // before any classify: right digit should be "-"
        read_digit(4'b0111, left_c);
        read_digit(4'b1110, right_c);
        $display("After reset:   left '%s'  right '%s'  (expect '0' and '-')", left_c, right_c);
        if (left_c != "0" || right_c != "-") errors = errors + 1;

        // test images 0, 3, 5, 9 through the real buttons and display
        for (k = 0; k < 10; k = k + 3) begin
            sw = (k == 6) ? 4'd5 : k;          // 0, 3, 5, 9
            press_classify;
            wait (led[1] == 1'b1);             // done LED
            read_digit(4'b0111, left_c);
            read_digit(4'b1110, right_c);
            $display("sw = %0d:  left '%s'  right '%s'  (expect '%0d' and '%0d')",
                     sw, left_c, right_c, sw, expected[sw]);
            if (left_c != ("0" + sw) || right_c != ("0" + expected[sw])) errors = errors + 1;
        end

        // invalid switch value: left shows E, button ignored, old result stays
        sw = 4'd12;
        press_classify;
        repeat (1000) @(posedge clk);
        read_digit(4'b0111, left_c);
        read_digit(4'b1110, right_c);
        $display("sw = 12:  left '%s'  right '%s'  (expect 'E' and the previous result '9')", left_c, right_c);
        if (left_c != "E" || right_c != "9" || led[0]) errors = errors + 1;

        if (errors == 0) $display("PASS: board wrapper shows the right digits");
        else             $display("FAIL: %0d checks failed", errors);
        $finish;
    end

endmodule
