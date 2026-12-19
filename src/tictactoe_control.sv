import tictactoe_pkg::*;

module tictactoe_control (
    input  logic       clk,
    input  logic       rst,
    input  logic       start,
    input  logic [8:0] x_bitboard,
    input  logic [8:0] o_bitboard,
    input  logic       max,

    output logic       done,
    output logic       busy,
    output logic [3:0] best_move_index,
    output logic signed [1:0] best_score // +1 = X wins, 0 = draw, -1 = O wins
);

    typedef enum logic [3:0] {
      IDLE, WAIT_ROOT, EXPAND, CHECK_TERM, WAIT_TERM,
      PUSH_CHILD, WAIT_PUSH, SCORE_LEAF, WAIT_UPDATE,
      BACKPROP, WAIT_POP, UPDATE_PARENT, DONE
    } state_t;

    state_t state;

    logic [8:0] live_move_bit;
    logic [3:0] live_move_index;

    logic [3:0] first_root_move_index;
    logic [3:0] first_child_move_index;

    // Latched registers
    logic [8:0] latched_move_bit;
    logic [3:0] latched_move_index;

    logic x_wins, o_wins, is_draw, is_terminal;

    logic       stack_push;
    logic       stack_pop;
    logic       stack_update;
    node_frame_t stack_push_data;
    node_frame_t stack_update_data;
    node_frame_t topData;
    logic [3:0] stack_pointer;

    node_frame_t popped_frame;
    logic signed [3:0] leaf_score;

    logic [8:0] root_legal_moves;
    logic [8:0] child_legal_moves;
    logic [8:0] next_x_bitboard;
    logic [8:0] next_o_bitboard;

    assign busy = (state != IDLE) && (state != DONE);
    assign done = (state == DONE);
    assign best_move_index = popped_frame.best_move_index;

    // Only the sign of the score is sent to the host
    assign best_score = (popped_frame.best_score > 0) ?  2'sd1 : (popped_frame.best_score < 0) ? -2'sd1 : 2'sd0;

    // Scores. A win is worth 10 minus the number of pieces on the board, so a faster win scores higher and a slower loss scores lower.
    // A win needs at least 5 pieces, so scores stay within -5..+5.
    localparam logic signed [3:0] SCORE_ZERO = 4'sd0;
    localparam logic signed [3:0] SCORE_MIN  = -4'sd8; // Starting score for max (worse than any result)
    localparam logic signed [3:0] SCORE_MAX  = 4'sd7;  // Starting score for min (worse than any result)

    logic [8:0] latched_next_x_bitboard;
    logic [8:0] latched_next_o_bitboard;

    logic [3:0] piece_count;   // Pieces on the board after the move being checked
    logic signed [3:0] win_score;

    always_comb begin
        piece_count = '0;
        for (int i = 0; i < 9; i++) begin
            piece_count = piece_count + latched_next_x_bitboard[i] + latched_next_o_bitboard[i];
        end
        win_score = $signed(4'd10 - piece_count); // Only used for wins (5-9 pieces), so 1..5
    end

    always_comb begin
        if (topData.player_to_move) begin
            next_x_bitboard = topData.x_bitboard | latched_move_bit;
            next_o_bitboard = topData.o_bitboard;
        end else begin
            next_x_bitboard = topData.x_bitboard;
            next_o_bitboard = topData.o_bitboard | latched_move_bit;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state              <= IDLE;
            stack_push         <= '0;
            stack_pop          <= '0;
            stack_update       <= '0;
            popped_frame       <= '0;
            leaf_score         <= '0;
            latched_move_bit   <= '0;
            latched_move_index <= '0;
            stack_push_data    <= '0;
            stack_update_data  <= '0;
        end else begin
            stack_push   <= '0;
            stack_pop    <= '0;
            stack_update <= '0;

            case (state)
                IDLE: begin
                    if (start) begin
                        stack_push_data.x_bitboard        <= x_bitboard;
                        stack_push_data.o_bitboard        <= o_bitboard;
                        stack_push_data.player_to_move    <= max;
                        stack_push_data.remaining_moves   <= root_legal_moves;
                        // Max starts with the lowest score; Min starts with the highest
                        stack_push_data.best_score        <= max ? SCORE_MIN : SCORE_MAX;
                        stack_push_data.best_move_index   <= first_root_move_index;
                        stack_push_data.parent_move_index <= 4'd15;

                        stack_push <= '1;
                        state      <= WAIT_ROOT;
                    end
                end

                WAIT_ROOT: begin
                    state <= EXPAND;
                end

                EXPAND: begin
                    if (topData.remaining_moves != 0) begin
                        latched_move_bit   <= live_move_bit;
                        latched_move_index <= live_move_index;
                        state              <= CHECK_TERM;
                    end else begin
                        state <= BACKPROP;
                    end
                end

                CHECK_TERM: begin
                    latched_next_x_bitboard <= next_x_bitboard;
                    latched_next_o_bitboard <= next_o_bitboard;
                    state                   <= WAIT_TERM;
                end

                WAIT_TERM: begin
                    if (is_terminal) begin
                        if (x_wins)      leaf_score <= win_score;   // X wins: positive
                        else if (o_wins) leaf_score <= -win_score;  // O wins: negative
                        else             leaf_score <= SCORE_ZERO;  // Draw
                        state <= SCORE_LEAF;
                    end else begin
                        stack_update_data                 <= topData;
                        stack_update_data.remaining_moves <= topData.remaining_moves & ~latched_move_bit;
                        stack_update                      <= '1;
                        state                             <= PUSH_CHILD;
                    end
                end

                PUSH_CHILD: begin
                    stack_push_data.x_bitboard        <= latched_next_x_bitboard;
                    stack_push_data.o_bitboard        <= latched_next_o_bitboard;
                    stack_push_data.player_to_move    <= ~topData.player_to_move;
                    stack_push_data.remaining_moves   <= child_legal_moves;
                    // Child player initialization
                    stack_push_data.best_score        <= (~topData.player_to_move) ? SCORE_MIN : SCORE_MAX;
                    stack_push_data.best_move_index   <= first_child_move_index;
                    stack_push_data.parent_move_index <= latched_move_index;

                    stack_push <= '1;
                    state      <= WAIT_PUSH;
                end

                WAIT_PUSH: begin
                    state <= EXPAND;
                end

                SCORE_LEAF: begin
                    stack_update_data <= topData;
                    stack_update_data.remaining_moves <= topData.remaining_moves & ~latched_move_bit;

                    if (topData.player_to_move) begin // max maximizing
                        if (leaf_score > topData.best_score) begin
                            stack_update_data.best_score      <= leaf_score;
                            stack_update_data.best_move_index <= latched_move_index;
                        end
                    end else begin                    // min minimizing
                        if (leaf_score < topData.best_score) begin
                            stack_update_data.best_score <= leaf_score;
                            stack_update_data.best_move_index <= latched_move_index;
                        end
                    end
                    stack_update <= '1;

                    // The stack applies the update at the end of the next cycle.
                    // Going straight to EXPAND would read the old remaining_moves and evaluate the same move twice.
                    state <= WAIT_UPDATE;
                end

                WAIT_UPDATE: begin
                    state <= EXPAND;
                end

                BACKPROP: begin
                    popped_frame <= topData;
                    stack_pop <= '1;

                    if (stack_pointer == 4'd1) begin
                        state <= DONE;
                    end else begin
                        state <= WAIT_POP;
                    end
                end

                WAIT_POP: begin
                    state <= UPDATE_PARENT;
                end

                UPDATE_PARENT: begin
                    stack_update_data <= topData;
                    stack_update <= '1;

                    if (topData.player_to_move) begin // Parent is max maximizing
                        if (popped_frame.best_score > topData.best_score) begin
                            stack_update_data.best_score <= popped_frame.best_score;
                            stack_update_data.best_move_index <= popped_frame.parent_move_index;
                        end
                    end else begin                    // Parent is min minimizing
                        if (popped_frame.best_score < topData.best_score) begin
                            stack_update_data.best_score      <= popped_frame.best_score;
                            stack_update_data.best_move_index <= popped_frame.parent_move_index;
                        end
                    end

                    // Remaining_moves was already updated before the child was pushed, so EXPAND can safely read it while this update lands.
                    state <= EXPAND;
                end

                DONE: begin
                    // Done
                end

                default: state <= IDLE;
            endcase
        end
    end

    board_mask root_mask_inst (
        .x_bitboard(x_bitboard), .o_bitboard(o_bitboard),
        .occupied(), .legal_moves(root_legal_moves), .invalid()
    );

    board_mask child_mask_inst (
        .x_bitboard(latched_next_x_bitboard), .o_bitboard(latched_next_o_bitboard),
        .occupied(), .legal_moves(child_legal_moves), .invalid()
    );

    move_extractor main_move_extractor (
        .remaining_moves(topData.remaining_moves),
        .move_bit(live_move_bit), .move_index(live_move_index), .valid()
    );

    move_extractor root_seeder (
        .remaining_moves(root_legal_moves),
        .move_bit(), .move_index(first_root_move_index), .valid()
    );

    move_extractor child_seeder (
        .remaining_moves(child_legal_moves),
        .move_bit(), .move_index(first_child_move_index), .valid()
    );

    game_terminal_check terminal_state_inst (
        .x_bitboard(latched_next_x_bitboard), .o_bitboard(latched_next_o_bitboard),
        .x_wins(x_wins), .o_wins(o_wins), .is_draw(is_draw), .is_terminal(is_terminal)
    );

    stack search_stack_inst (
        .clk(clk), .rst(rst),
        .push(stack_push), .pop(stack_pop), .update(stack_update),
        .push_data(stack_push_data), .update_data(stack_update_data),
        .top_data(topData), .stack_pointer(stack_pointer),
        .full(), .empty()
    );

endmodule
