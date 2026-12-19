"""Generate expected answers for tb_tictactoe_control.sv.

Walks every reachable, non-finished Tic-Tac-Toe position and solves it with
a plain recursive minimax that uses the same rules as the hardware:

  * A win scores 10 minus the number of pieces on the board (faster wins
    score higher), positive for X and negative for O. A draw scores 0.
  * X maximizes, O minimizes.
  * Moves are tried from index 0 to 8, and a move only replaces the current
    best if it is strictly better, so ties go to the lowest index.

Each line of expected.txt is:  x_board o_board x_to_move best_move score_sign
(hex; score_sign is 2-bit two's complement: 1 = X wins, 0 = draw, 3 = O wins).
"""
import functools

WIN_MASKS = [0x007, 0x038, 0x1C0, 0x049, 0x092, 0x124, 0x111, 0x054]


def wins(board):
    return any((board & m) == m for m in WIN_MASKS)


@functools.lru_cache(maxsize=None)
def minimax(x, o, x_to_move):
    best_score, best_move = None, None
    for i in range(9):
        if (x | o) >> i & 1:
            continue
        nx, no = (x | 1 << i, o) if x_to_move else (x, o | 1 << i)
        pieces = bin(nx | no).count("1")
        if wins(nx):
            score = 10 - pieces
        elif wins(no):
            score = -(10 - pieces)
        elif (nx | no) == 0x1FF:
            score = 0
        else:
            score = minimax(nx, no, not x_to_move)[0]
        if best_score is None or (score > best_score if x_to_move else score < best_score):
            best_score, best_move = score, i
    return best_score, best_move


def reachable_positions():
    seen, out = set(), []

    def walk(x, o, x_to_move):
        if (x, o) in seen:
            return
        seen.add((x, o))
        if wins(x) or wins(o) or (x | o) == 0x1FF:
            return
        out.append((x, o, x_to_move))
        for i in range(9):
            if not (x | o) >> i & 1:
                walk(*((x | 1 << i, o) if x_to_move else (x, o | 1 << i)), not x_to_move)

    walk(0, 0, True)
    return out


if __name__ == "__main__":
    positions = reachable_positions()
    with open("expected.txt", "w") as f:
        for x, o, x_to_move in positions:
            score, move = minimax(x, o, x_to_move)
            sign = (score > 0) - (score < 0)
            f.write(f"{x:03x} {o:03x} {int(x_to_move)} {move:x} {sign & 3:x}\n")
    print(f"Wrote {len(positions)} positions to expected.txt")
