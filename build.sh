#!/bin/bash
# Assembles the engine (chess.s -> ./chess) and the VM benchmark (bench.s -> ./bench) with the ArduinoOS
# repo's assembler and library. Set AOS to the ArduinoOS checkout if it is not at the default location
# (it needs 'make pc' run there).
set -e
cd "$(dirname "$0")"
AOS="${AOS:-/home/dan/Documents/Programming/ArduinoOS}"
for prog in chess bench; do
	[ -f "$prog.s" ] || continue
	out=$("$AOS/bin/aosf-asm" -I"$AOS/src/userspace/bin" "$prog.s" "$prog" 2>&1) || { echo "$out"; exit 1; }
	# The assembler merges a db/dw line into another holding the same bytes: fatal for a table spread over
	# several lines, which must stay contiguous
	if echo "$out" | grep -E '^MERGE (evalTable|castleMaskTable|pieceRankTable)'; then
		echo "error: a table line was merged away (make its contents unique)"; exit 1
	fi
	echo "$prog: $(stat -c %s "$prog") bytes"
done
