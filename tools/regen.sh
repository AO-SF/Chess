#!/bin/bash
# Regenerates the generated files (gen.s, struct.s, tables.s, bench.s) from their tools, runs liveopt over
# the engine (both front ends) and builds. Run it after editing a generator or tools/evalweights.json.
# (book.s is not regenerated: that needs Stockfish, see tools/genbook.py.)
# Note: the committed gen.s and struct.s have a few more liveopt conversions (about 10 bytes) than a fresh
# regeneration gives (they were optimised over several rounds of edits), so only regenerate when changing them.
set -e
cd "$(dirname "$0")/.."
python3 tools/gengen.py | python3 tools/peephole.py - > gen.s
python3 tools/genstruct.py | python3 tools/peephole.py - > struct.s
python3 tools/gentables.py > tables.s
python3 tools/genbench.py > bench.s
python3 tools/liveopt.py
./build.sh
