#!/bin/bash
# Assembles the engine (chess.s -> ./chess) and the VM benchmark (bench.s -> ./bench) with the ArduinoOS
# repo's assembler and library. Set AOS to the ArduinoOS checkout if it is not at the default location
# (it needs 'make pc' run there).
set -e
cd "$(dirname "$0")"
AOS="${AOS:-/home/dan/Documents/Programming/ArduinoOS}"
for prog in chess bench; do
	[ -f "$prog.s" ] || continue
	"$AOS/bin/aosf-asm" -I"$AOS/src/userspace/bin" "$prog.s" "$prog"
	echo "$prog: $(stat -c %s "$prog") bytes"
done
