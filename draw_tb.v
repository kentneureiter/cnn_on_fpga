`timescale 1ns / 1ps
// draw_tb.v
// Tests drawing mode end to end, with a simulated PS/2 mouse:
//   1. the mouse receives the 0xF4 "enable" command and answers 0xFA; led[2] (mouse enabled) turns on
//   2. left button held while moving: the canvas cells under the cursor turn white
//   3. right button: the canvas clears
//   4. the canvas is filled with demo image 7 and classified: the display must show "d" and "7"
// The real PS/2 clock is about 12 kHz; this mouse model runs faster (100 kHz) to keep the
// simulation short. Debounce and mouse start-up delays are also shortened.
// Needs every design source and .mem file. Use Run All.

module draw_tb;

    reg clk = 0;
    always #5 clk = ~clk;                      // 100 MHz

    reg  [15:0] sw   = 0;
    reg         btnC = 0, btnU = 1, btnL = 0;
    wire [6:0]  seg;
    wire        dp;
    wire [3:0]  an, led;
    wire [3:0]  vr, vg, vb;
    wire        hs, vs;
    wire        PS2Clk, PS2Data;

    pullup (PS2Clk);                           // the board's pull-up resistors
    pullup (PS2Data);

    top_board uut (
        .clk(clk), .sw(sw), .btnC(btnC), .btnU(btnU), .btnL(btnL),
        .seg(seg), .dp(dp), .an(an), .led(led),
        .vgaRed(vr), .vgaGreen(vg), .vgaBlue(vb), .Hsync(hs), .Vsync(vs),
        .PS2Clk(PS2Clk), .PS2Data(PS2Data)
    );
    defparam uut.u_db.STABLE_CYCLES       = 50;
    defparam uut.u_db_clear.STABLE_CYCLES = 50;
    defparam uut.u_mouse.INIT_DELAY       = 1000;

    // ---------------- simulated mouse (the device side of PS/2) ----------------
    reg m_clk_low = 0, m_dat_low = 0;
    assign PS2Clk  = m_clk_low ? 1'b0 : 1'bz;
    assign PS2Data = m_dat_low ? 1'b0 : 1'bz;

    localparam HALF = 500;                     // half clock period in cycles (5 us)

    // receive one byte the host sends (host already pulled data low and released the clock)
    task mouse_receive(output [7:0] b);
        integer i;
        reg [9:0] bits;
        begin
            for (i = 0; i < 10; i = i + 1) begin        // 8 data, parity, stop
                repeat (HALF) @(posedge clk); m_clk_low = 1;   // host changes data after this edge
                repeat (HALF) @(posedge clk); m_clk_low = 0;
                bits[i] = PS2Data;                              // sample on the rising edge
            end
            m_dat_low = 1;                                      // acknowledge bit
            repeat (HALF) @(posedge clk); m_clk_low = 1;
            repeat (HALF) @(posedge clk); m_clk_low = 0;
            m_dat_low = 0;
            b = bits[7:0];
        end
    endtask

    // send one byte to the host: start, 8 data bits (LSB first), odd parity, stop
    task mouse_send(input [7:0] b);
        integer i;
        reg [10:0] fr;
        begin
            fr = {1'b1, ~^b, b, 1'b0};
            for (i = 0; i < 11; i = i + 1) begin
                m_dat_low = ~fr[i];                             // data changes while the clock is high
                repeat (HALF/2) @(posedge clk); m_clk_low = 1;  // host reads it on this falling edge
                repeat (HALF)   @(posedge clk); m_clk_low = 0;
                repeat (HALF/2) @(posedge clk);
            end
            m_dat_low = 0;
            repeat (HALF) @(posedge clk);
        end
    endtask

    task mouse_packet(input left, input right, input signed [8:0] mdx, input signed [8:0] mdy);
        begin
            mouse_send({2'b00, mdy[8], mdx[8], 1'b1, 1'b0, right, left});
            mouse_send(mdx[7:0]);
            mouse_send(mdy[7:0]);
            repeat (2000) @(posedge clk);
        end
    endtask

    // ---------------- 7-segment reader (same as top_board_tb) ----------------
    function [7:0] seg2chr(input [6:0] s);
        case (s)
            7'b1000000: seg2chr = "0";  7'b1111001: seg2chr = "1";
            7'b0100100: seg2chr = "2";  7'b0110000: seg2chr = "3";
            7'b0011001: seg2chr = "4";  7'b0010010: seg2chr = "5";
            7'b0000010: seg2chr = "6";  7'b1111000: seg2chr = "7";
            7'b0000000: seg2chr = "8";  7'b0010000: seg2chr = "9";
            7'b0111111: seg2chr = "-";  7'b0000110: seg2chr = "E";
            7'b0100001: seg2chr = "d";  7'b1111111: seg2chr = " ";
            default:    seg2chr = "?";
        endcase
    endfunction

    task read_digit(input [3:0] an_pattern, output [7:0] ch);
        begin
            @(posedge clk);
            while (an !== an_pattern) @(posedge clk);
            #1 ch = seg2chr(seg);
        end
    endtask

    // ---------------- test ----------------
    reg  [7:0] cmd, left_c, right_c;
    integer    i, errors, white, nonzero;

    initial begin
        errors = 0;
        repeat (5) @(posedge clk);
        btnU = 0;                                    // release reset

        // 1. start-up handshake: wait for the host's request to send (clock held low, then data low)
        wait (PS2Clk === 1'b0);
        wait (PS2Clk === 1'b1 && PS2Data === 1'b0);
        mouse_receive(cmd);
        $display("Mouse received command 0x%h (expect f4)", cmd);
        if (cmd !== 8'hF4) errors = errors + 1;
        repeat (1000) @(posedge clk);
        mouse_send(8'hFA);                           // acknowledge
        repeat (100) @(posedge clk);
        $display("led[2] mouse enabled = %b (expect 1)", led[2]);
        if (led[2] !== 1'b1) errors = errors + 1;

        // 2. drawing mode; cursor starts at (320, 240) = canvas cell row 14, col 14
        sw[15] = 1;
        repeat (2000) @(posedge clk);                // canvas cleared at reset; switches synchronized
        mouse_packet(1, 0, 0, 0);                    // press left button
        for (i = 0; i < 4; i = i + 1)
            mouse_packet(1, 0, 16, 0);               // move right one cell at a time, button held
        mouse_packet(0, 0, 0, -9'sd48);              // release, move down 3 cells (PS/2 up is positive)
        $display("Cursor now at (%0d, %0d) (expect 384, 288)", uut.cur_x, uut.cur_y);
        if (uut.cur_x !== 384 || uut.cur_y !== 288) errors = errors + 1;

        // a 2x2 brush along row 14..15, columns 14..19 should be white: 12 cells, nothing else
        white = 0;
        for (i = 0; i < 784; i = i + 1)
            if (uut.u_draw.mem[i] == 8'd255) white = white + 1;
        $display("Painted cells: %0d (expect 12); cell (14,14) = %0d, cell (15,19) = %0d, cell (16,14) = %0d",
                 white, uut.u_draw.mem[14*28+14], uut.u_draw.mem[15*28+19], uut.u_draw.mem[16*28+14]);
        if (white != 12 || uut.u_draw.mem[14*28+14] != 255 || uut.u_draw.mem[15*28+19] != 255 ||
            uut.u_draw.mem[16*28+14] != 0) errors = errors + 1;

        // 3. right button clears the canvas
        mouse_packet(0, 1, 0, 0);
        mouse_packet(0, 0, 0, 0);
        nonzero = 0;
        for (i = 0; i < 784; i = i + 1)
            if (uut.u_draw.mem[i] != 0) nonzero = nonzero + 1;
        $display("After right click: %0d non-zero cells (expect 0)", nonzero);
        if (nonzero != 0) errors = errors + 1;

        // 4. put demo image 7 on the canvas (as if drawn) and classify it in drawing mode
        for (i = 0; i < 784; i = i + 1)
            uut.u_draw.mem[i] = uut.u_cnn.rom.mem[7*784 + i];
        sw[3:0] = 4'd2;                              // image switches must be ignored in drawing mode
        btnC = 1; repeat (200) @(posedge clk); btnC = 0;
        wait (led[0] === 1'b1);                      // busy
        wait (led[1] === 1'b1);                      // done
        read_digit(4'b0111, left_c);
        read_digit(4'b1110, right_c);
        $display("Drawing mode display: left '%s' right '%s' (expect 'd' and '7')", left_c, right_c);
        if (left_c != "d" || right_c != "7") errors = errors + 1;

        if (errors == 0) $display("PASS: mouse, drawing, clearing and canvas classification all work");
        else             $display("FAIL: %0d checks failed", errors);
        $finish;
    end

endmodule
