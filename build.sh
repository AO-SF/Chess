#!/bin/bash
# Assembles the engine (chess.s -> ./chess), the curses interface (play.s -> ./chessplay) and the VM benchmark
# (bench.s -> ./bench) with the ArduinoOS
# repo's assembler and library. Set AOS to the ArduinoOS checkout if it is not at the default location
# (it needs 'make pc' run there).
set -e
cd "$(dirname "$0")"
AOS="${AOS:-/home/dan/Documents/Programming/ArduinoOS}"
build() {  # build PROG SRC
	prog=$1; src=$2
	out=$("$AOS/bin/aosf-asm" --verbose -I"$AOS/src/userspace/bin" "$src" "$prog" 2>&1) || { echo "$out" | grep -v '^\s'; exit 1; }
	# the engine's board must be at 0x8100 (see layout.s)
	if [ "$prog" != bench ]; then
		at=$(echo "$out" | grep -o 'symbol=board, ramOffset=[0-9A-F]*' | sed 's/.*=//')
		if [ "$at" != 8100 ]; then
			echo "error: $prog: board at 0x$at, not 0x8100: change RamPad in $src by $((0x8100 - 0x$at))"; exit 1
		fi
	fi
	if [ "$prog" = chess ]; then
		# nothing may follow lineBuf: the command loop's stack starts right after it (a library's variables
		# land there if its file is only pulled in by another library's requireend: requireend it in chess.s)
		lb=$(echo "$out" | grep -o 'symbol=lineBuf, ramOffset=[0-9A-F]*' | sed 's/.*=//')
		after=$(echo "$out" | grep -o 'symbol=[A-Za-z0-9_]*, ramOffset=[0-9A-F]*' | sed 's/symbol=//; s/, ramOffset=/ /' |
			while read -r sym off; do [ $((0x$off)) -gt $((0x$lb)) ] && echo -n "$sym "; done; true)
		if [ -n "$after" ]; then
			echo "error: variables after lineBuf: $after"; exit 1
		fi
	fi
	# The assembler merges a db/dw line into another holding the same bytes: fatal for a table spread over
	# several lines, which must stay contiguous
	if echo "$out" | grep -E '^MERGE (evalTable|evalBaseTable|castleMaskTable|pieceRankTable)'; then
		echo "error: a table line was merged away (make its contents unique)"; exit 1
	fi
	echo "$prog: $(stat -c %s "$prog") bytes"
}
# two at a time, as the assembler takes several seconds for each (bench, the smallest, after the first)
ok=0
build chess chess.s & chess=$!
{ [ ! -f play.s ] || build chessplay play.s; } & play=$!
wait $chess || ok=1
{ [ ! -f bench.s ] || build bench bench.s; } & bench=$!
wait $play || ok=1
wait $bench || ok=1
exit $ok
