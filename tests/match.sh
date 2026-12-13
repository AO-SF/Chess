#!/bin/bash
# Plays engine binary A against engine binary B in the emulator with fastchess, at a node limit per move
# (deterministic, so the machine's load doesn't matter).
# Usage: tests/match.sh A B [games] [nodes] [concurrency] [extra fastchess args...]
# e.g. cp chess /tmp/old; (make a change); ./build.sh; tests/match.sh chess /tmp/old 400 2000 8
# Needs fastchess (FASTCHESS, default ronitron's copy), an opening book (BOOK, default 8moves_v3.pgn) and a
# python with python-chess (PY). PGN=file saves the games.
set -e
cd "$(dirname "$0")/.."
A=$(realpath "$1"); B=$(realpath "$2")
GAMES=${3:-200}; NODES=${4:-2000}; CONC=${5:-4}
shift $(( $# < 5 ? $# : 5 ))
AOS="${AOS:-/home/dan/Documents/Programming/ArduinoOS}"
FASTCHESS="${FASTCHESS:-/home/dan/Documents/Programming/ronitron/testing/fastchess}"
BOOK="${BOOK:-/home/dan/Documents/Programming/ronitron/testing/8moves_v3.pgn}"
# through the bridge, which keeps the position commands short enough for the engine's line buffer
PY="${PY:-/tmp/claude-1000/s/663736107760/scratchpad/venv/bin/python}"
BRIDGE=$(realpath tools/bridge.py)
# NODES_B gives B a different node limit (e.g. to make up for A being slower per node)
"$FASTCHESS" -engine cmd="$PY" args="$BRIDGE --emu --engine $A" name=A nodes="$NODES" \
	-engine cmd="$PY" args="$BRIDGE --emu --engine $B" name=B nodes="${NODES_B:-$NODES}" \
	-each tc=inf -rounds $((GAMES / 2)) -games 2 -repeat -concurrency "$CONC" \
	-openings file="$BOOK" format=pgn order=random -recover -ratinginterval 50 \
	-pgnout file="${PGN:-/dev/null}" "$@"
