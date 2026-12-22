#!/bin/bash
# Perft regression test: runs the engine in the ArduinoOS emulator (aosf-emu) on standard positions and checks the
# leaf counts. Usage: tests/perft.sh [maxnodes]   (skips cases with more nodes than maxnodes; default 100000)
# NOBUILD=1 tests the existing build (tests/run has just built it).
set -u
cd "$(dirname "$0")/.."
AOS="${AOS:-/home/dan/Documents/Programming/ArduinoOS}"
EMU="$AOS/bin/aosf-emu"
MAX=${1:-100000}
[ -n "${NOBUILD:-}" ] || ./build.sh > /dev/null || { echo "build failed"; exit 2; }

# fen|depth|expected
cases=(
"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1|3|8902"
"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1|4|197281"
"r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1|1|48"
"r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1|2|2039"
"r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1|3|97862"
"8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1|3|2812"
"8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1|4|43238"
"r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1|3|9467"
"r2q1rk1/pP1p2pp/Q4n2/bbp1p3/Np6/1B3NBn/pPPP1PPP/R3K2R b KQ - 0 1|3|9467"
"rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8|3|62379"
"r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10|3|89890"
"8/8/8/8/8/8/1k6/R3K2R w KQ - 0 1|3|2513"
"r3k2r/8/8/8/8/8/8/4K3 b kq - 0 1|3|3189"
"8/8/1k6/2b5/2pP4/8/5K2/8 b - d3 0 1|4|13931"
"8/5k2/8/2Pp4/2B5/1K6/8/8 w - d6 0 1|4|13931"
"K1k5/8/P7/8/8/8/8/8 w - - 0 1|6|2217"
"8/P1k5/K7/8/8/8/8/8 w - - 0 1|6|92683"
"4k3/1P6/8/8/8/8/K7/8 w - - 0 1|6|217342"
"8/k1P5/8/1K6/8/8/8/8 w - - 0 1|7|567584"
"n1n5/PPPk4/8/8/8/8/4Kppp/5N1N b - - 0 1|1|24"
"n1n5/PPPk4/8/8/8/8/4Kppp/5N1N b - - 0 1|3|9483"
)
pass=0; fail=0; skip=0
for c in "${cases[@]}"; do
	IFS='|' read -r fen depth expected <<< "$c"
	if [ "$expected" -gt "$MAX" ]; then skip=$((skip+1)); continue; fi
	got=$(printf 'position fen %s\nperft %s\nquit\n' "$fen" "$depth" | "$EMU" --count ./chess 2>/tmp/perft-count.$$ | sed -n 's/^Nodes searched: //p')
	count=$(sed -n 's/instructions: \([0-9]*\) executed.*/\1/p' /tmp/perft-count.$$)
	if [ "$got" = "$expected" ]; then
		pass=$((pass+1)); echo "ok   $expected  ($((count / expected)) instr/leaf)  $fen d$depth"
	else
		fail=$((fail+1)); echo "FAIL got '$got' expected $expected  $fen d$depth"
	fi
done
rm -f /tmp/perft-count.$$
echo "passed $pass, failed $fail, skipped $skip"
[ $fail -eq 0 ]
