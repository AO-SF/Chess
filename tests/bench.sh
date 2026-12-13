#!/bin/bash
# Searches a fixed set of positions to a fixed depth in the emulator, and prints the total nodes, the VM
# instructions executed (the real cost on the board) and the instructions per node. A quick check that a
# search change does what was intended, alongside tests/match.sh for whether it plays better.
# Usage: tests/bench.sh [depth] [engine]
cd "$(dirname "$0")/.."
DEPTH=${1:-4}; ENGINE=${2:-./chess}
AOS="${AOS:-/home/dan/Documents/Programming/ArduinoOS}"
FENS=(
"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
"r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"
"r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4"
"r1bq1rk1/pp2bppp/2n1pn2/3p4/2PP4/2N1PN2/PP3PPP/R2QKB1R w KQ - 0 8"
"2r3k1/pp3ppp/4p3/3pP3/3P4/P4N2/1P3PPP/2R3K1 w - - 0 25"
"8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1"
"r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10"
"6k1/5ppp/8/8/8/8/1r3PPP/3R2K1 w - - 0 30"
)
input=""
for f in "${FENS[@]}"; do input+="position fen $f"$'\n'"go depth $DEPTH"$'\n'; done
out=$(printf '%s' "$input" | "$AOS/bin/aosf-emu" --count "$ENGINE" 2>&1)
nodes=0
while read -r n; do nodes=$((nodes + n)); done < <(echo "$out" | grep -B1 '^info string ram' | grep -o 'nodes [0-9]*' | awk '{print $2}')
instr=$(echo "$out" | grep -o 'instructions: [0-9]*' | awk '{print $2}')
echo "$out" | grep '^bestmove' | tr '\n' ' '; echo
echo "depth $DEPTH: nodes $nodes, instructions $instr, per node $((instr / nodes))"
