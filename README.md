# FPGA Tic-Tac-Toe Minimax AI

A Tic-Tac-Toe AI written in SystemVerilog and running on a PYNQ-Z2 FPGA. The FPGA searches the entire game tree with minimax, so it plays perfectly: it never loses, and it wins whenever its opponent makes a mistake. You play against it from a Python program on your computer, which talks to the FPGA over UART.

The search is a depth-first search with an explicit stack instead of recursion, since hardware has no call stack. I checked the search against a software minimax on every reachable position (4,520 of them), then synthesized and implemented the design with AMD Vivado and ran it on the board at 125 MHz.

I wrote most of this project before my [RISC-V processor](https://github.com/EwanRedgrift/RV32I-Single-Cycle). Coming back to it afterwards, I found a build that didn't compile, a scoring rule that didn't prefer fast wins, wasted search cycles and almost no testing. [What went wrong](#what-went-wrong) covers each one and how I fixed it.

![System overview](docs/images/tictactoe_system.svg)

The diagram shows every module, the logic between them, and the signals that connect them, using the names from the RTL. All three diagrams in this README have editable draw.io versions in [`docs/`](docs/).

## Demo

[![AI winning playing as X](https://img.youtube.com/vi/ZjctwWpLDHU/maxresdefault.jpg)](https://youtu.be/ZjctwWpLDHU)
AI winning playing as X.

[![Draw with AI playing as O](https://img.youtube.com/vi/tpSMH_JPTNU/maxresdefault.jpg)](https://youtu.be/tpSMH_JPTNU)
Draw with AI playing as O.

## How it works

### The board

The board is two 9-bit **bitboards**, one for X and one for O. Bit `i` is cell `i`:

```
 0 | 1 | 2
---+---+---
 3 | 4 | 5
---+---+---
 6 | 7 | 8
```

Everything is bitwise logic:

- **Legal moves:** `~(x_bitboard | o_bitboard)`.
- **Next move to try:** the lowest set bit of the remaining moves, `moves & (~moves + 1)`.
- **Wins:** the board is compared against the eight winning lines (3 rows, 3 columns, 2 diagonals) with bit masks.

### Minimax

X is the maximizing player and O is the minimizing player. A finished game is scored from X's point of view:

| Result | Score |
| ------ | ----: |
| X wins | `10 - pieces on the board` |
| Draw   | `0` |
| O wins | `-(10 - pieces on the board)` |

Counting the pieces makes a faster win worth more than a slower one, so the AI wins as soon as it can and, if it is losing, holds out as long as possible. A win needs at least five pieces, so scores stay between -5 and +5 and fit in 4 bits.

Because the score is always from X's side, the same hardware plays either side: when the AI is X it picks the highest score, and when it is O it picks the lowest. The player chooses which side to play in the Python program.

When several moves have the same score, the AI picks the lowest-numbered cell, so its play is deterministic.

### Why a full search is enough

Tic-Tac-Toe has no hidden information and no randomness, and the game tree is small enough to search completely on every move. With perfect play from both sides the game is a draw, so an AI that searches everything can never lose. When the opponent makes a mistake, the search finds the winning line.

### Depth-first search with an explicit stack

Software minimax is usually recursive, but hardware has no call stack. Instead, the FPGA keeps an explicit stack of search positions. Each entry stores what is needed to pause a position and come back to it later:

![Stack entry and the top-of-stack read](docs/images/stack_frame.svg)

- X and O bitboards
- Player to move
- Moves not yet explored
- Best score and best move found so far
- The move that led to this position

An entry is 40 bits, and the stack holds 10, enough for the deepest game. The stack is built from flip-flops rather than block RAM, so it uses 400 of the design's 676 flip-flops.

A state machine in `tictactoe_control.sv` runs the search:

![Search state machine](docs/images/search_fsm.svg)

1. **Expand:** take the next unexplored move from the top position.
2. **Check:** play the move and check whether the game is over.
3. **If it isn't over,** push the new position onto the stack and expand it.
4. **If it is over,** score it and update the top position's best score and move.
5. **When a position has no moves left,** pop it and pass its best score up to its parent.

When the starting position is popped, its best move is the answer.

The stack applies a push, pop or update one clock cycle after the state machine asks for it. Four of the thirteen states (dashed in the diagram) do nothing except wait for that write to land before the stack is read again. [Future work](#future-work) has ideas for removing them.

### Repository layout

```
src/
  tictactoe_top.sv        Top level: UART, request handling, watchdog, reset synchronizer
  tictactoe_control.sv    Minimax search state machine
  tictactoe_pkg.sv        Stack entry type
  stack.sv                Explicit search stack
  board_mask.sv           Occupied squares and legal moves
  move_extractor.sv       Picks the lowest-numbered remaining move
  win_check.sv            Checks the eight winning lines
  game_terminal_check.sv  Win / draw detection
  uart_rx.sv, uart_tx.sv  UART receiver and transmitter
constraints/
  tictactoe.xdc           PYNQ-Z2 pins and 125 MHz clock
python/
  tictactoe_serial_interface.py  Terminal game that talks to the FPGA
sim/
  tb_tictactoe_control.sv  Exhaustive test of the search
  tb_tictactoe_top.sv      End-to-end test over UART
  gen_expected.py          Software minimax that makes expected.txt
  expected.txt             Expected answer for every reachable position
docs/
  *.xml                    Editable draw.io diagrams
  images/                  The same diagrams as SVG
build.tcl                  Builds the bitstream and timing reports in Vivado
```

## Talking to the FPGA

The Python program keeps track of the game, takes the player's moves, and asks the FPGA for a move whenever it is the AI's turn.

### Protocol

UART at 115200 baud, 8 data bits, no parity, 1 stop bit. The computer sends 3 bytes:

| Byte | Bits | Meaning |
| ---- | ---- | ------- |
| 0 | `[7:0]` | X bitboard, cells 0–7 |
| 1 | `[7:0]` | O bitboard, cells 0–7 |
| 2 | `[0]` | X bitboard, cell 8 |
| 2 | `[1]` | O bitboard, cell 8 |
| 2 | `[2]` | Player to move (1 = X, 0 = O) |

The FPGA replies with 1 byte:

| Bits | Meaning |
| ---- | ------- |
| `[3:0]` | Best move (cell 0–8) |
| `[5:4]` | Result with perfect play, 2-bit two's complement: `+1` X wins, `0` draw, `-1` O wins |

If a request stops partway through, a watchdog discards it after 100 ms and the FPGA waits for a new one, so the two sides can never get stuck out of step.

### Wiring

The PYNQ-Z2's on-board USB UART is connected to the ARM processor, not the FPGA fabric, so I used a 3.3 V USB-to-serial adapter on **PMOD A**:

| Adapter | FPGA pin | Signal |
| ------- | -------- | ------ |
| TX  | Y18 (PMOD A pin 1) | `rx_pin` |
| RX  | Y19 (PMOD A pin 2) | `tx_out` |
| GND | PMOD A GND | |

Button **BTN0** resets the design.

## Simulation

The `sim/` folder has two testbenches:

- `tb_tictactoe_control.sv` runs the search on **every reachable unfinished position (4,520)** and checks the move and score against a plain recursive minimax in `gen_expected.py`.
- `tb_tictactoe_top.sv` sends real UART requests to `tictactoe_top`, the same bytes the Python program sends, and checks the replies.

To run them with [Icarus Verilog](https://steveicarus.github.io/iverilog/) from the `sim/` folder:

```
python gen_expected.py

iverilog -g2012 -o control.vvp ../src/tictactoe_pkg.sv ../src/board_mask.sv ../src/win_check.sv \
    ../src/game_terminal_check.sv ../src/move_extractor.sv ../src/stack.sv \
    ../src/tictactoe_control.sv tb_tictactoe_control.sv
vvp -n control.vvp

iverilog -g2012 -o top.vvp ../src/tictactoe_pkg.sv ../src/board_mask.sv ../src/win_check.sv \
    ../src/game_terminal_check.sv ../src/move_extractor.sv ../src/stack.sv \
    ../src/tictactoe_control.sv ../src/uart_rx.sv ../src/uart_tx.sv ../src/tictactoe_top.sv \
    tb_tictactoe_top.sv
vvp -n top.vvp
```

The package file has to come first, because the other files import it. `expected.txt` is already included, so the Python step is only needed if you change the scoring. The exhaustive test takes a minute or two.

Results:

| Test | Result |
| ---- | ------ |
| Exhaustive search test | 4,520 / 4,520 positions match |
| UART end-to-end test | 4 / 4 requests answered correctly |
| Longest search (empty board) | 3,928,837 cycles, **31.4 ms** at 125 MHz |

### Results

Implemented in AMD Vivado 2026.2 and tested on a PYNQ-Z2 at 125 MHz.

| Resource (after synthesis) | Usage |
| -------------------------- | ----: |
| LUTs       |   435 |
| Flip-flops |   676 |
| Block RAM  |     0 |
| DSP        |     0 |

| Timing (post-route) | Slack |
| ------------------- | ----: |
| WNS (setup) | +1.843 ns |
| WHS (hold)  | +0.143 ns |
| WPWS (pulse width) | +3.500 ns |

All timing checks pass at 125 MHz. The worst path takes about 6.2 ns of the 8 ns clock period, so the design would run at roughly 160 MHz.

All ten of the slowest paths start at the stack pointer. One bit of it drives 145 loads, because every read of the top stack entry goes through a 10-to-1 mux of 40-bit entries selected by `stack_pointer - 1` (see the [stack diagram](#depth-first-search-with-an-explicit-stack)). The worst path runs from the stack pointer, through that mux and the move extractor, into the state machine's next state and the latched-move register. About 75–80% of its delay is routing rather than logic.

<img width="4284" height="5712" alt="PYNQ-Z2 running the Tic-Tac-Toe AI" src="https://github.com/user-attachments/assets/fa95bb9b-a622-47df-bde4-df2cceb1ae0d" />

## What went wrong

I built this before my RISC-V processor, and it shows. Coming back to it, most of the problems weren't in the minimax idea but in how I organized, changed and tested the code.

**Structure**

- **Splitting the design into modules broke it.** The design started as one large file. When I split it into separate modules, I renamed a module (`mask` to `board_mask`) and a struct field (`bestmove_index` to `best_move_index`) but missed some of the places that used the old names. I didn't rebuild before pushing, so the version on GitHub didn't compile at all.
- **The modules were split too finely.** `board_mask` is one OR and one NOT, and `game_terminal_check` creates a whole `board_mask` just to get `x_bitboard | o_bitboard`. `move_extractor` is instantiated three times. Every small module adds ports and names that have to stay in sync with the code that uses them, and keeping those names in sync is exactly what broke. Now I would only make a separate module where there is a real boundary, like the stack, the UARTs and the search state machine, and write one-line logic inline.

**The search**

- **It didn't take the fastest win.** Every win originally scored +1, however long it took, so the AI would sometimes skip a win it could take right away in favour of one a few moves later. It still won, but it looked odd. Scoring by the number of pieces on the board fixed it.
- **Every finished game was scored twice.** The stack applies an update one clock cycle after it is requested. After scoring a finished game, the state machine went straight back to choosing the next move, read the stack before the update landed, and picked the same move again. The answers were still right, but about a sixth of the search time was wasted. Waiting one cycle fixed it and cut the longest search from 37.6 ms to 31.4 ms.
- **It failed timing until I added registers.** The first version didn't meet 125 MHz, so I added registers to split the longest paths: the chosen move is latched in `EXPAND`, and the next board is latched in `CHECK_TERM` before the win check runs. Reading the timing report now shows they are still needed. The worst path ends at that latched-move register with only 1.8 ns to spare, and without it the win check and scoring would sit on the same path.

**Hardware and testing**

- **The reset button wasn't synchronized.** A button press can arrive at any moment relative to the clock, so it should go through two flip-flops before reaching synchronous logic. I already did this for the UART input, but not for reset.
- **Tested only by playing.** Playing games on the board showed it worked in the positions I happened to try. With no testbench, nothing caught the broken refactor either. Checking all 4,520 reachable positions against a software minimax proves the search for every position the game can reach, and running it before each push would have caught the build error straight away.

## Future work

- **Keep the top stack entry in its own register.** Pushes would move it into memory and pops would load it back, which takes the 10-to-1 mux and the stack pointer's large fanout off the critical path.
- **Remove the wait states.** If the stack forwarded a pending write to its output, the state machine wouldn't need to wait a cycle after each push, pop and update.
- **Add alpha-beta pruning** to skip branches that can't change the result, which would shorten the search considerably.
- **Send the full score.** The engine already computes a score from -5 to +5, but only its sign is sent. The move and the full signed score fit exactly in the reply byte, so the Python program could say "AI wins in 2 moves".
- **Check requests.** Neither side checks the board it is given. `board_mask` already has an `invalid` output that nothing uses, and a full or already-won board is still searched.
- **Tidy the code:** rename the `max` input to `x_to_move`, which describes what it actually means, and fold the one-line modules into the code that uses them.
- **Try a bigger game** such as Connect Four, where a full search no longer fits and a depth limit and evaluation function are needed.

## Tools

- SystemVerilog
- AMD Vivado 2026.2
- Icarus Verilog (simulation)
- draw.io (diagrams)
- PYNQ-Z2
- Python with PySerial
