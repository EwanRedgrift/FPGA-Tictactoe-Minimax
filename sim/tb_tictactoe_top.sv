`timescale 1ns/1ps

// End-to-end test through the UART: sends the same 3-byte requests as the
// Python script and checks the 1-byte replies.

module tb_tictactoe_top;
    localparam int CLK_FREQ     = 125_000_000;
    localparam int BAUD_RATE    = 115_200;
    localparam int CLKS_PER_BIT = CLK_FREQ / BAUD_RATE;

    logic clk = 1'b0;
    logic rst = 1'b1;
    logic rx_pin = 1'b1;
    logic tx_out;

    always #4 clk = ~clk; // 125 MHz

    tictactoe_top #(.CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE)) dut (
        .clk, .rst, .rx_pin, .tx_out
    );

    integer errors = 0;

    task automatic send_byte(input logic [7:0] b);
        rx_pin <= 1'b0;                                    // start bit
        repeat (CLKS_PER_BIT) @(posedge clk);
        for (int i = 0; i < 8; i++) begin                  // data, LSB first
            rx_pin <= b[i];
            repeat (CLKS_PER_BIT) @(posedge clk);
        end
        rx_pin <= 1'b1;                                    // stop bit
        repeat (CLKS_PER_BIT) @(posedge clk);
    endtask

    task automatic receive_byte(output logic [7:0] b);
        @(negedge tx_out);                                 // start bit
        repeat (CLKS_PER_BIT / 2) @(posedge clk);          // middle of start bit
        for (int i = 0; i < 8; i++) begin
            repeat (CLKS_PER_BIT) @(posedge clk);
            b[i] = tx_out;
        end
        repeat (CLKS_PER_BIT) @(posedge clk);              // stop bit
    endtask

    task automatic query(input logic [8:0] x, input logic [8:0] o, input logic x_to_move,
                         input logic [3:0] exp_move, input int exp_score);
        logic [7:0] reply;
        fork
            begin
                send_byte(x[7:0]);
                send_byte(o[7:0]);
                send_byte({5'b0, x_to_move, o[8], x[8]});
            end
            receive_byte(reply);
        join
        if (reply[3:0] !== exp_move || $signed(reply[5:4]) !== exp_score) begin
            errors++;
            $display("FAIL x=%03h o=%03h: got move %0d score %0d, expected move %0d score %0d",
                     x, o, reply[3:0], $signed(reply[5:4]), exp_move, exp_score);
        end else begin
            $display("ok   x=%03h o=%03h %s to move -> move %0d score %0d",
                     x, o, x_to_move ? "X" : "O", reply[3:0], $signed(reply[5:4]));
        end
    endtask

    initial begin
        repeat (5) @(posedge clk);
        rst <= 1'b0;
        repeat (5) @(posedge clk);

        // Board indices:  0 | 1 | 2
        //                 3 | 4 | 5
        //                 6 | 7 | 8
        query(9'h003, 9'h018, 1'b1, 4'd2, 1);  // X on 0,1, O on 3,4, X to move: X wins at 2
        query(9'h103, 9'h018, 1'b0, 4'd5, -1); // X on 0,1,8, O on 3,4, O to move: O wins now at 5, not later
        query(9'h000, 9'h000, 1'b1, 4'd0, 0);  // Empty board: draw
        query(9'h010, 9'h000, 1'b0, 4'd0, 0);  // X in the centre: O takes a corner

        if (errors == 0) $display("PASS");
        else             $display("FAIL (%0d errors)", errors);
        $finish;
    end
endmodule
