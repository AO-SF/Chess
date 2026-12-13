# Chess for ArduinoOS

A UCI chess engine that runs inside [ArduinoOS](https://github.com/AO-SF/ArduinoOS) on an Arduino Mega 2560,
written in the OS's own assembly language (interpreted by its VM), with a PC-side bridge so that chess GUIs can
play it.

## Building

`./build.sh` assembles `chess.s` into `./chess` (the engine) and `bench.s` into `./bench` (a VM timing benchmark),
using the assembler and library of an ArduinoOS checkout (`AOS`, default `/home/dan/Documents/Programming/ArduinoOS`,
after `make pc` there). ArduinoOS's local-only `chesslocal` package runs this script and installs them as
`/usr/games/chess` and `/usr/games/chessbench`.

`gen.s`, `tables.s` and `bench.s` are generated: edit `tools/gengen.py`, `tools/gentables.py` or
`tools/genbench.py` and rerun them (`python3 tools/gengen.py > gen.s` etc.).

## Commands

Standard UCI (`uci`, `isready`, `ucinewgame`, `position startpos|fen ... [moves ...]`, `go`, `quit`), plus:

- `perft N` - counts the leaf nodes N plies deep, per root move, with the total and the time taken
- `d` - prints the board, side to move, castling rights, en passant square, score, check, hash key and piece lists

`go` understands `depth`, `movetime`, `wtime`/`btime`/`winc`/`binc`/`movestogo`. The engine does not read input
while searching, so `stop` and `infinite` are not supported (an infinite search stops at depth 40). Input lines
longer than 194 characters are discarded (and the board's terminal cuts lines at 127 characters anyway).

## Playing it from a GUI

`tools/bridge.py` makes the engine look like a normal UCI engine (needs python-chess, and pyserial for serial):

    python3 tools/bridge.py --serial /dev/ttyACM0      # the board over USB
    python3 tools/bridge.py --tcp 192.168.0.128 --password PASSWORD   # the board over WiFi (telnetd)
    python3 tools/bridge.py --kernel                   # the PC build of ArduinoOS
    python3 tools/bridge.py --emu                      # the standalone emulator

e.g. `cutechess-cli -engine cmd="python3 tools/bridge.py --serial /dev/ttyACM0" ...`. It types the engine's command
at the shell, filters out the prompt, echo and kernel log lines, rewrites positions as a FEN plus the last few moves
(to fit the terminal's line length while still showing repetitions), and sends one command at a time.

## Tests

- `tests/perft.sh [maxnodes]` - perft on standard positions, in the emulator
- `tests/perftrandom.py [games] [depth] [seed]` - perft of random positions checked against python-chess
- `tests/selfplay.py [games] [depth] [bridge args]` - plays against a random mover through the bridge
- `tools/profile.py "position startpos" "go depth 4"` - runs commands in the emulator and shows where the VM
  instructions went, by function and by label

## Design

- **Board:** 0x88, at a fixed RAM address (0x8100) with 33 bytes of padding either side, so a square is a pointer
  and moving along a ray is one `incN`/`decN`. Each board byte has flag bits (white piece, black piece, empty) that
  single `skipN` instructions test; the padding and the 0x88 holes have none, so rays stop at the edge without any
  bounds test. The hole to the right of each square holds the list index of the piece on it.
- **Piece lists** per side (king first), so generation does not scan the board.
- **Moves** are 16 bits, `from<<8|to`, with flags in the bits 0x88 squares never use. Generated moves are pushed
  straight onto the VM stack: a move is an `xor` of the target pointer with a per-piece key, and a `push16`.
- **Generation** is staged: captures and promotions (best first by MVV-LVA), then quiet moves. Moves are
  pseudo-legal; a move leaving the king attacked is rejected after making it.
- **Evaluation:** material plus piece-square tables (Michniewski's simplified evaluation), kept incrementally by
  `makeMove`. The tables are bytes in the program (no RAM).
- **Search:** fail-soft alpha-beta with quiescence (captures), check extensions, iterative deepening, and
  repetition detection with a 16 bit hash. No transposition table (no RAM for one).
- **RAM:** about 0x21D bytes of variables and board, then the stack (search frames and move lists, roughly
  100-150 bytes a ply). The search stops going deeper (returning the static eval) once the stack nears 1.5 KB,
  since ArduinoOS keeps every process's RAM in one shared 2.5 KB `/tmp`. `go` reports the most used as
  `info string ram N`.

## Speed

Measured with `bench` on the board, and `aosf-emu --count` for instruction counts: about 500 VM instructions per
perft leaf and 1000 per search node. On the hardware almost all of the time goes on reading progmem (the program
and its tables, about 1.2 ms per read of up to 32 bytes), so code locality matters more than instruction count.
