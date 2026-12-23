#!/bin/bash
# Builds csim into OUT (default: ./csim), optimised with a profile of a short match of its own.
# usage: build.sh [OUT] [BOOK.fen EVAL]     (without a book and evaluation: a plain build)
set -e
out=$(realpath "${1:-csim}"); if [ -n "$3" ]; then book=$(realpath "$2"); eval=$(realpath "$3"); fi; cd "$(dirname "$(realpath "$0")")"
F="-O3 -march=native -Wall -Wextra"
if [ -n "$3" ]; then
	d=$(mktemp -d); trap 'rm -r "$d"' EXIT
	gcc $F -fprofile-generate -fprofile-update=atomic -fprofile-dir="$d" -o "$d/csim" main.c -lm -lpthread
	nice -n 19 "$d/csim" match quiet=1 games=300 threads=1 tc=180+2 book="$book" eval="$eval" costs=costs.txt A deltaMargin=80 B > /dev/null
	gcda=$(find "$d" -name '*.gcda' | head -1)
	gcc $F -fprofile-use="$gcda" -Wno-missing-profile -o "$out" main.c -lm -lpthread
else
	gcc $F -o "$out" main.c -lm -lpthread
fi
