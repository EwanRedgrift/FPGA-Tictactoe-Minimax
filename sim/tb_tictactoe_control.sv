`timescale 1ns/1ps

// Exhaustive test of the minimax engine.
// Runs every reachable, unfinished position from expected.txt (made by
// gen_expected.py) and checks the returned move and score.

module tb_tictactoe_control;
    logic clk = 1'b0;
    logic rst = 1'b1;
    logic start = 1'b0;
    logic [8:0] x_bitboard, o_bitboard;
    logic       max;

    logic       done, busy;
    logic [3:0] best_move_index;
    logic signed [1:0] best_score;

    always #4 clk = ~clk; // 125 MHz

    tictactoe_control dut (
        .clk, .rst, .start,
        .x_bitboard, .o_bitboard, .max,
        .done, .busy, .best_move_index, .best_score
    );

    integer fd, n;
    integer positions = 0, errors = 0;
    longint cycles, max_cycles = 0;
    string  path;

    logic [8:0] exp_x, exp_o;
    logic       exp_x_to_move;
    logic [3:0] exp_move;
    logic [1:0] exp_score;

    initial begin
        if (!$value$plusargs("EXPECTED=%s", path)) path = "expected.txt";
        fd = $fopen(path, "r");
        if (fd == 0) begin
            $display("Could not open %s. Run gen_expected.py first.", path);
            $finish;
        end

        n = $fscanf(fd, "%h %h %h %h %h\n", exp_x, exp_o, exp_x_to_move, exp_move, exp_score);
        while (n == 5) begin
            x_bitboard = exp_x;
            o_bitboard = exp_o;
            max        = exp_x_to_move;

            rst <= 1'b1;
            repeat (2) @(posedge clk);
            rst <= 1'b0;
            @(posedge clk);
            start <= 1'b1;
            @(posedge clk);
            start <= 1'b0;

            cycles = 0;
            while (!done) begin
                @(posedge clk);
                cycles++;
            end
            if (cycles > max_cycles) max_cycles = cycles;
            positions++;

            if (best_move_index !== exp_move || best_score !== exp_score) begin
                errors++;
                if (errors <= 10)
                    $display("MISMATCH x=%03h o=%03h %s to move: got move %0d score %0d, expected move %0d score %0d",
                             exp_x, exp_o, exp_x_to_move ? "X" : "O",
                             best_move_index, best_score, exp_move, $signed(exp_score));
            end

            n = $fscanf(fd, "%h %h %h %h %h\n", exp_x, exp_o, exp_x_to_move, exp_move, exp_score);
        end

        $display("Checked %0d positions, %0d mismatches. Longest search: %0d cycles.",
                 positions, errors, max_cycles);
        if (errors == 0) $display("PASS");
        else             $display("FAIL");
        $finish;
    end
endmodule
