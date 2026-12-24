# Chess for ArduinoOS

A UCI chess engine that runs inside [ArduinoOS](https://github.com/AO-SF/ArduinoOS) on an Arduino Mega 2560,
written in the OS's own assembly language (interpreted by its VM), with a PC-side bridge so that chess GUIs can
play it, and `chessplay`, a full screen interface for playing it on the board's own terminal.

## Building

`./build.sh` assembles `chess.s` into `./chess` (the engine), `play.s` into `./chessplay` (the interface) and
`bench.s` into `./bench` (a VM timing benchmark),
using the assembler and library of an ArduinoOS checkout (`AOS`, default `/home/dan/Documents/Programming/ArduinoOS`,
after `make pc` there). ArduinoOS's local-only `chesslocal` package runs this script and installs them as
`/usr/local/chess` and `/usr/local/chessbench` (and `/usr/games/chessplay`).

The engine itself is `core.s` and the files it lists, shared by the front ends: `chess.s` (UCI, with
`go.s`, `ucireport.s`, `perft.s` and `boardprint.s`) and `play.s` (the curses interface). The search reports
through functions each front end defines (`reportBook`, `reportIteration`, `reportFinished`, `pollHook`; see
`rootSearch` in `root.s`).

`gen.s`, `struct.s`, `tables.s` and `bench.s` are generated: edit `tools/gengen.py`, `tools/genstruct.py`,
`tools/gentables.py` or `tools/genbench.py`, rerun them (`python3 tools/gengen.py | python3 tools/peephole.py - >
gen.s`, the same for `genstruct.py > struct.s`; `python3 tools/gentables.py > tables.s`), then run
`python3 tools/liveopt.py` (`tools/regen.sh` does all of this), which rewrites all of the engine's files in place (it is idempotent, so also run it
after editing any file by hand).

- `tools/peephole.py` turns a `mov` into a scratch register plus an ALU op, load or store into one ALU immediate
  or absolute load/store instruction, when the register is r5 or the destination.
- `tools/liveopt.py` does the same for any register whose value isn't needed afterwards, and turns `cmp`/`cmps`
  plus a skip into one compare-and-skip instruction (`skiplt r1 r2`, `skipeq r0 0`). It decides with a register
  liveness analysis over the whole engine (through jumps, skips, calls and returns), and assembles the result to
  undo any skip the assembler rejects (one covering more than one machine instruction).

So the engine needs ArduinoOS e7bcf34 or later (assembler and kernel); built with 30bb21b or later, whose assembler
fuses skip+jmp and mov r0+syscall pairs into single instructions (5% fewer executed), it needs that kernel too. The evaluation's values come from
`tools/evalweights.json` (see "Evaluation" below).

build.sh also checks that the board landed at 0x8100: if a variable is added or removed, it says how much to
change the padding in `layout.s` by.

## Commands

Standard UCI (`uci`, `isready`, `ucinewgame`, `position startpos|fen ... [moves ...]`, `go`, `quit`), plus:

- `perft N` - counts the leaf nodes N plies deep, per root move, with the total and the time taken
- `d` - prints the board, side to move, castling rights, en passant square, score, check, hash key and piece lists

`go` understands `depth`, `nodes`, `movetime`, `wtime`/`btime`/`winc`/`binc`/`movestogo`. The one option,
`RamLimit` (bytes, default 1500), caps the RAM the search uses (see "RAM" below). The engine does not read input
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

`--emu --board-clock --tc BASE+INC` plays in board time: aosf-emu's clock then runs at the Arduino's speed
(ArduinoOS a0b8bbe, within about 2% of the board), and the bridge keeps the engine's game clock itself, charging
each move the time in the engine's final `info nodes N time T` line.

## Playing it on the board

`chessplay` plays against you on a VT100 terminal (the board's serial console, or telnet), 80x24: the board on
the left (dark squares in reverse video, white pieces in capitals), and on the right the game, the engine's
thinking (depth, score from white's point of view, principal variation) and the keys:

- arrows (or i j k l) move the cursor `[ ]`; Enter or space picks a piece (`< >`) and then its destination
  (a pawn reaching the last rank becomes a queen)
- or type a move, e.g. `e2e4` or `e7e8n`, then Enter (Backspace corrects it)
- `u` takes back your last move (and the engine's reply), `s` switches sides (the engine plays the side to
  move: pressing it every move makes the engine play itself), `n` new game, `q` quit
- `+`/`-` set the level: 1 and 2 search to depth 1 and 2, 3-6 think for up to 3, 10, 30 and 60 s a move (half
  of that on average); the opening book is used at levels 3-6
- any key while the engine thinks makes it move at once

The game ends on mate, stalemate, the 50 move rule, a threefold repetition (within the last 16 plies) or too
little material. The game's moves are kept for taking back (up to 128 plies; after that the game goes on
without it). It is the same engine (`core.s`), built with this front end instead of the UCI one; it uses up to
1600 bytes of RAM for the search (the UCI engine's RamLimit option, 1500 by default there).

## Tests

- `tests/run` - all of the regression tests below that check something (build, perft, state, interface), plus
  a short bench; `PY=` a python with python-chess
- `tests/play.py` - the interface in the emulator: typed and cursor moves, an illegal move, taking back, a new
  game, switching sides, and two games of the engine against itself to the end, checked with python-chess
- `tests/state.py` - the search leaves the position unchanged, and the incrementally kept state matches a fresh
  setup from a FEN, for random positions
- `tests/endgames.py [--depth N] [--games N] [--sets KPK,KRK,...]` - plays won bare king endings against the
  tablebase's best defence and counts the mates and the wins thrown away (needs the Syzygy tables; not in `tests/run`)
- `tests/perft.sh [maxnodes]` - perft on standard positions, in the emulator
- `tests/perftrandom.py [games] [depth] [seed]` - perft of random positions checked against python-chess
- `tests/selfplay.py [games] [depth] [bridge args]` - plays against a random mover through the bridge
- `tests/bench.sh [depth] [engine]` - searches a fixed set of positions and reports nodes and VM instructions
- `tests/match.sh A B [games] [nodes] [concurrency]` - plays two engine binaries against each other in the
  emulator with fastchess at a node limit per move, or with `TC=120+1` at a time control in board time
  (about 15 minutes for 1000 games at 120+1)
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
- **Evaluation:** tapered: middle game and end game sums of piece-square values (material included), blended
  by the game phase, all kept incrementally by `makeMove`. The piece-square tables are bytes above a base value
  per piece type, white's only (black's mirrored and negated), with the middle game byte on the 0x88 square and
  the end game byte in the hole beside it (768 bytes a set instead of 3 KB; the base values are added when a piece comes
  or goes; 0.8% more VM instructions a node, -3 +/- 4 Elo in 4000 games at 120+1, together with reading
  the book from a file). There are four sets, for the enemy king being on its first two ranks on files a-c, d-e or f-h, or
  further up (`zone.s`); when a king changes zone, the enemy pieces are counted again. A rook on a file without pawns, or
  with enemy pawns only, and the bishop pair have bonuses, kept incrementally too (`files.s`).
  The tables are in the program (no RAM),
  fitted to the engine's own games (below). Plus special handling when one side has a bare king (`endgame.s`,
  tables from `gentables.py`), since the fitted tables shuffled won endings into repetitions. With pawns only, the
  score is replaced by K+P v K rules, the best pawn's plus 150 for each other: the bare king can't catch the pawn
  (a win in 99.3% of such positions, by the tablebase), our king is on a key square (94.8%), or else how much
  nearer our king is than the bare one to the square two in front of the pawn. Otherwise a mop-up bonus: 20 per step
  of the bare king's Manhattan distance from the centre and 16 per step the kings are closer than 14, plus, with a
  bishop and a knight, 30 per step towards a corner of the bishop's colour, all doubled since the king zones came (below). Mates from 32 won positions each at
  depth 3 (`tests/endgames.py`), with the mop-up alone -> now, which includes the longer repetition history:
  K+P 27 -> 31, K+P with the bare king in the pawn's square 14 -> 26, K+2P 30 -> 32, K+2B 11 -> 17, K+Q 32 -> 32,
  K+R 29 -> 29, K+B+N 0 -> 0 (not solved). At depth 2 the gains are small. No more VM instructions a
  node (1418, against 1421 before, at bench depth 4); +10 +/- 10 Elo
  at 2000 nodes a move (800 games).
  Plus a pawn and king structure score (`struct.s`): passed
  pawns by rank, king files without pawns and the pawn shield are on; doubled, isolated and connected pawns
  are supported but off (no weight), as they didn't pay for their cost. The score is computed from
  per-rank pawn bitmasks (a byte per rank and side, kept by `makeMove`) only after moves that change them,
  and saved with the rest of the state. Its terms are enabled by giving them weights in `evalweights.json`.
- **Search:** fail-soft alpha-beta with PVS, quiescence (captures, with delta pruning, and skipping captures by a piece worth more than a pawn-guarded victim),
  horizon evasions (a node at depth 0 in check is searched one ply more, full width), null move pruning, reverse
  futility and futility pruning, the history rule (skipping quiet moves which look useless, below), iterative deepening with
  the previous iteration's principal variation searched first, killer moves, MVV-LVA capture ordering, and
  repetition detection with a 16 bit hash (two rounds of multiply-xorshift of piece and square: one round
  let mirrored white and black moves cancel out, so after both sides castled, say, Re1 Re8 gave the key of the
  position before them; the fix, with the search no longer leaving the key's updates off after it, was +26 +/- 11
  nElo at 120+1, 4000 games). A triangular PV table (72 bytes) gives the whole line in the info
  output. No transposition table (no RAM for one).
- **Opening book:** a file, `book.bin` in this repository, read from the board's SD card as
  `/media/sd/extras/chessbk.bin` (an 8.3 name, which the board can create; or the path given as the program's first argument: `chess PATH`, `chessplay PATH`;
  the bridge's `--emu` mode passes `book.bin`). Without the file there is no book. 800 moves for 693 positions,
  generated by `tools/genbook.py` with Stockfish (1 s a position): a tree grown from the start position, keeping the
  moves within 30 cp of the best (3 at plies 0-1, 2 at plies 2-5, then 1), heaviest lines first, so the main lines
  run to about move 6-12. Entries are 4 bytes, (16 bit position key, move) big endian, sorted by key, after an
  index of each 32-entry block's first key: a probe is two reads (the index, then two blocks), as each read of
  the SD card takes ~0.1 s on the board (a probe ~0.35 s, `book.s`). Once a position isn't in the book, probing
  stops until `ucinewgame` (chessplay: a new game or a takeback), so moves out of the book don't pay for it. Only searches with a time limit use it (not `go
  depth`/`nodes`/`infinite`, so tests and benchmarks are unchanged); the move is played if it's legal (guarding
  against key clashes), picked at random by the clock among the position's book moves, and reported as `info
  string book`. Regenerate with e.g. `tools/genbook.py PATH/TO/stockfish` (needs python-chess and a built `chess`,
  whose `d` command gives the keys). It was in the program until both programs had to fit the board's flash.
- **RAM:** about 0x200 bytes of variables, board, piece lists and the PV table, then the line buffer and the stack (search
  frames and move lists, roughly 100-150 bytes a ply); the search starts its stack at the line buffer, as the
  command has been parsed by then. The search stops going deeper (returning the static eval) once the stack
  nears `RamLimit` bytes, since ArduinoOS keeps every process's RAM in one shared 2.5 KB `/tmp` (on the board
  init and the shell take ~550 bytes of it, and a telnet session ~700 more). `go` reports the most used as
  `info string ram N`.

## Evaluation

**The values are fitted to the engine's own games** (2026-12-23): `csim match dump=FILE` writes the quiet positions of a
match with the search's scores and the results, and `tools/csim/fit.c` fits the tables and the structure terms to them
(Gauss-Newton; millions of positions take seconds), in the assembly's form, a byte above a base value. `tojson.py` turns
the result into `evalweights.json` for `regen.sh`. The first fit (5-7M positions, 180+2) by the weight of the game's
result against the score: 0 +20, 0.3 +45, 0.6 +41, 1 -5 (each +/- 5 Elo at 180+2). Six more generations, each from 60000
games at 600+5 by the last one's evaluation, brought it to +72 +/- 3 at 180+2 (40000 games) and +75 +/- 5 at 600+5 (20000)
over the fit to ronitron's data below, levelling off after the third; +67 +/- 39 through the emulator (300 games).

Self-play flatters. At 350 nodes a move against other engines (2000 games each) the same change is +58 +/- 20 against
robocide 2.0 at 300 nodes, but -1 +/- 18 against Stockfish at 20 nodes. The search retuning below (+100 in self-play) is
+52 +/- 19 and +29 +/- 20 there, without what it gains from the clock. Fitting to Stockfish's scores (1000 nodes) of 1.5M of
the same positions instead was much worse in self-play (-64 to -140) and not clearly better outside (+16 to +27 +/- 17
against Stockfish, -8 to +34 +/- 20 against robocide), and so was the average of the two (-18 +/- 4; +40 and +105 over the
old search and evaluation, against +30 and +115).

**King zones, rook files and the bishop pair** came next, with the margins tuned again (reverse futility 38, futility 140,
delta per rank 252, delta margin 40, stand-pat margin 1400) and the values fitted again, two more generations: together
+26 +/- 3 at 180+2 (40000 games) and +29 +/- 5 at 600+5 (14000), with 7% more VM instructions a node; at equal nodes, +28 +/- 20
against Stockfish and +16 +/- 21 against robocide (1600 games each). Through the emulator: +29 +/- 39
(300 games). The margins alone were +3 +/- 2 and +8 +/- 3.
The four zones, by a trial with estimated costs, about +15 +/- 4: better than the same mirrored for a king on either wing (+10).
The rook files and the bishop pair are nearly balanced by their real cost (without either: -2 +/- 3, -1 +/- 3). Doubled, isolated
and connected pawns weren't worth theirs. With the zones the pieces' values change as a bare king moves, which turned won
endings into repetitions (K+2B v K 48 -> 33 mates of 48), so the mop-up is doubled: K+Q 48, K+R 45, K+2B 42 (three or four
times it was no better).

Before that, `tools/tune` fitted the evaluation to positions from ronitron's training data (quiet positions labelled with
ronitron's search score and the game result), minimising the Texel loss (sigmoid of the eval against a blend
of the two) by Gauss-Newton. `gn.py OUT.npz` fits; `tojson.py OUT.npz ../evalweights.json` writes the values
for `gentables.py`. `--extras` adds candidate terms (pawn structure, bishop pair, rook files, king shelter...)
to measure how much each would improve the fit, before deciding whether one is worth its cost on the board.
`tools/genstruct.py` turns the weights of the structure terms (`extras` in `evalweights.json`) into
`struct.s`, leaving out the code for terms without a weight.

Measured so far (1000 nodes a move, fastchess through the bridge): the fitted piece-square tables were worth
+47 +/- 24 Elo over the simplified evaluation tables. All six structure terms are worth about +36 at equal
nodes, but cost about 23% more VM instructions per node. At equal time (the other engine given that many more
nodes, 800 games each): all six terms 0 +/- 19, passed pawns alone (7% dearer) -3 +/- 17, passed pawns plus
the two king terms (11% dearer) +21 +/- 19, so that set is the default. A bishop pair bonus (refitted with it:
27/54) was +5 +/- 16 at 1000 nodes but -12 +/- 15 at 120+1 in board time (1000 games each), so it was left out.
Kept almost free (bishop counts in the castle byte's spare bits, updated only on captures and promotions, 1% more
instructions per node), it was again no measurable gain: +10 and -7 +/- 11 in two runs of 4000 games at 120+1,
-11 +/- 22 at 600+5 (1000 games).

**The search was retuned on 2026-12-23** with `tools/csim` (below): +107 +/- 3 Elo at 180+2 (40000 games) and +99 +/- 5
at 600+5 (20000) over the version before, and +99 +/- 40 through the emulator at 180+2 (300 games). It's self-play, so
expect less against others. (The margins have changed again since, above.) In order:
- Horizon evasions: +54 +/- 3 at 180+2, +43 +/- 5 at 600+5. Up to 2 or 4 plies further on gave the same.
- SPSA tuning of the margins and the clock's fractions together (1.8M games at 180+2): +56 +/- 3 and +40 +/- 5 on top.
  Reverse futility margin 150 -> 30, futility 250 -> 167, delta per rank 100 -> 187, delta margin 50 -> 64; budget
  clock/15 + 3/4 inc -> clock/19 + 11/8 inc, no new iteration after 1/4 -> 5/16 of it, hard limit 1.5 -> 3.25 times it.
  A second run, with the depths too, gained nothing overall (+3 +/- 2, -3 +/- 2.5).
- The hard limit is capped at 60 s, instead of falling back to the budget when it overflowed: +24 +/- 4 at 600+5.
- Taken out, as they gained nothing any more: late move reductions and the mate test at the horizon (together
  -0.2 +/- 0.6 and -1.5 +/- 1.9 without them).
- Still needed: the guarded capture rule (-20 at both without it) and null move (-5 and -9).
- No gain: null move R=3 at every depth or from depth 1, reverse futility to depth 5, futility at depth 2, sorting quiet
  moves, razoring, playing a single legal move at once, mirrored king zones in the piece-square tables (+6 at best, before the
  evaluation was fitted to its own games).
- Losses: late move pruning (-38 at best), looking for mating checks at the horizon (-7 and -30).

The rest of this section is the history before that, from much smaller matches.

Time management was tuned the same way (board time, 1000 games a match): a budget per move of the clock/15 plus
3/4 of the increment (it was /25), and no new iteration once a quarter of it has gone (it was half), is +55 +/- 16
at 120+1 and +58 +/- 28 at 600+5 (400 games). Starting iterations later loses time on ones that seldom finish. An iteration already running may then go on to 1.5 times the
budget (at most half the time left): +29 +/- 15 at 120+1 and +22 +/- 25 at 600+5. With go movetime there is no
soft limit (no time to save).
Re-checked after the 1.32x faster VM (ArduinoOS 0e778f8, board clock re-timed in 51d542d), 1000 games each at
120+1 against /15 and a quarter: /12 -13 +/- 16, /20 -13 +/- 17, a soft limit of a third -2 +/- 15, a half
-23 +/- 17. A uniformly faster VM makes every iteration cheaper by the same factor, so the best fractions stay put.

The pruning was re-tested the same way, each feature switched off in turn against the full engine (1000 games at
120+1, normalised Elo of the version without it): delta pruning -62 +/- 22, reverse futility -17, futility -6,
LMR -4, null move +6 (all but delta within noise: at the depths the board reaches they hardly matter). A delta
margin of 50 instead of 200 is +27 +/- 15 (2000 games) at 120+1 and +9 +/- 28 (600 games) at 600+5; 100 was
+25 and -15, 25 and 300 worse.
Skipping qsearch captures by a piece worth more than its victim when a pawn guards the victim (a cheap stand-in
for SEE, 14% fewer nodes at bench depth 4) is +6 +/- 15 at 120+1 (2000 games) and +41 +/- 28 at 600+5 (600 games).
Counting knight guards too was -8 and -2; using the test in the main search at depth 1 or 1-2, -5 and -3.
Dropping the check extension is +26 +/- 15 at 120+1 (2000 games) and +20 +/- 28 at 600+5 (600 games).
Mate at the horizon: standing pat in check missed mates in 1 (a lichess game lost to a back-rank mate at depth 2).
Testing for check at qsearch's first ply and returning mate when there is no legal move (`hasLegalMove`; 6-7% more
instructions at bench depth 4-5) is +15 +/- 10 at 120+1 (2000 games) and -5 +/- 20 at 600+5 (600 games), so it is
on. Searching the evasions full width instead (depth 1) cost 21-36% more instructions; with the check test at every
qsearch node it was -84 +/- 40 (200 games). More LMR
(from the 3rd move, at depth 2) was -2 and -23, null move R=3 at every depth +4 (1000 games).
Reverse futility up to depth 5, futility at depth 2 (margin 250 a ply), and sorting quiet moves by their
piece-square gain (an insertion sort, from depth 2 or 3) all scored 50.0-50.2% (2000 games).

## The C engine (for tuning)

`tools/csim` is the engine again in C, searching exactly the same tree (move order, 16 bit hash clashes and the RAM limit
included), so that ideas can be tried over far more games than the emulator allows: ~5M nodes/s a core, ~300 games/s a core at
120+1 in board time, against about 0.5 through the emulator. The assembly is the real engine: `tests/csim.py` checks
that the two give the same scores, node counts, PVs and RAM use, so a change to the search or evaluation has to be made
in both.

    cd tools/csim; ./evalfile.py > now.eval        # the evaluation, from tables.s and evalweights.json
    ./openings.py 8moves_v3.pgn > book.fen
    ./build.sh csim book.fen now.eval              # (optimised with a profile; needs a CPU with BMI2)
    ./csim match games=20000 threads=2 tc=120+1 book=book.fen eval=now.eval costs=costs.txt A rfpMargin=100 B

The settings (`PARAMS` in `engine.h`) and the evaluation can differ between A and B. Time is board time: each kind of
work is counted and costed (`costs.txt`, fitted by `fitcost.py` to the emulator's board clock: within 1.2% rms a search,
no bias), so a new kind of work needs a counter and a cost. 20000 games give about +/- 4 Elo.

## Speed

On the board (ArduinoOS b71a9f3) the VM runs about 90k instructions a second, every instruction costing about
the same (~11 us, call/ret ~13 us each), so the measure is simply VM instructions: `aosf-emu --count`,
`tests/bench.sh`, and `tools/profile.py` for where they go. The engine needs about 1250
per search node (`tests/bench.sh`), so it searches roughly 90 nodes a second there.

Speed is worth a lot at this depth: in `csim`, 5% off every cost is +11 Elo and 10% is +25, at 180+2 and at 600+5. So the
hot paths were rewritten on 2026-12-23, searching the same tree: 1551 -> 1243 instructions a node, +51 +/- 4 at 180+2 (24000
games), +55 +/- 6 at 600+5 (9000), +68 +/- 32 through the emulator (300). What helped:
- Whether a move could have given check is looked up from its squares and piece (`maybeInCheck`, search.s) before testing
  the king's square for attacks. The quiescence search knows when it isn't in check too, so most captures there need no
  attack test after them.
- A move's score and hash key changes for its two squares are made together, as are a captured piece's (make.s), and
  taking back an ordinary move has its own path.
- Small fields of the search's stack frame are read with one offset load, and functions called from one place are inline.

The margins and the clock were then tuned again (SPSA, 1.2M games at 180+2): reverse futility 36, futility 187, delta per rank
280 with no other margin; a budget of clock/25 + 15/8 inc, no new iteration after a third of it, hard limit 4.5 times it. +7 +/- 2
at 180+2 (40000 games) and +6 +/- 4 at 600+5 (16000); too little to see through the emulator (+2 +/- 26, 300 games).

**The history rule** (2026-12-23) skips a quiet move before making it, when not in check, if the static evaluation after it wouldn't
reach alpha *and* its destination square hasn't been good lately, unless it gives check (`searchHist` in search.s). "Good lately" is a
byte per side and square, moved up when a quiet move there beats alpha and down when it doesn't (128 bytes of RAM). It was found by
searching for one: 5M quiet moves were recorded in `csim` with 37 cheap facts about each and whether it beat alpha, and rules were built
up a fact at a time, paying for their instructions and for the good moves they lost. This one held nearly all of the gain (7 more were
worth 0-3 Elo each). Skipping moves that give check loses, even rarely.
+18 +/- 4 at 180+2 (24000 games), +21 +/- 6 at 600+5 (12000), +26 +/- 36 through the emulator (300 games at 180+2), including the
margins tuned with it: reverse futility 27, futility 268, no new iteration after two fifths of the budget. How much to skip at higher
depths depends on the time: with less than 5 s a move, more than at depth 1; with more time, less (the same setting for both costs
10-20 Elo at one of them, so check any change at both).

**Eight table sets** (2026-12-23): which piece-square tables a side uses now depends on its own king's zone and on whether the enemy
had a queen when the search started, as well as on the enemy king's zone (zone.s). All 32 combinations were trained on 11M positions of
the engine's own games, and the most alike merged down to 8 sets (8 did as well as 32). Moves cost nothing extra; the pieces are counted
again when a king changes zone. +13 +/- 4 at 180+2 (24000 games), +17 +/- 6 at 600+5 (12000), +23 +/- 37 through the emulator (300).
Against other engines: at 180+2 -2 +/- 8 (Stockfish, 20 nodes) and +13 +/- 9 (robocide, 2000 nodes), at 600+5 +16 +/- 13 (40 nodes)
and +22 +/- 14 (4000). `chessplay` keeps the four sets it had (`tools/evalweights-play.json`), as a second copy would not fit in flash.
`tools/csim/fit.c` can't fit files with a `setmap` yet.

**Repetitions** (2026-12-23) are only looked for where one is possible: not after a capture or a pawn move, nor two plies back, and the
game's history (32 positions, was 16) starts again at each capture or pawn move. +11 +/- 2 at 180+2 (20000 games in `csim`), +11 +/- 4 at
600+5 (8000); +7 of it isn't the time saved but fewer false draws, as different positions can have the same 16 bit key.
The bridge used to send only as many moves as fit in one line, about 9, so a repetition further back went unseen: on lichess, two bishops
up, the engine drew by moving its king round three squares (each position came back after 12 plies). Since 2026-12-24 the rest of
the history follows in lines of a command of our own, `moves m1 m2 ...`, which makes more moves from the current position. With an engine
without it, the bridge goes back to one line. Replaying that game, the engine now leaves the repetition at each move.

Tried and not worth it: pattern tables (n-tuples: the pieces on a few neighbouring squares index a table of learned values). Free they
are +115 at 180+2 with huge tables, and +57 with one of 1331 entries shared by the whole board, but every move changes several patterns,
seen from both sides: with the lookups' estimated cost (2.3 ms a move) that is +6 +/- 8, and the other forms were no better.
