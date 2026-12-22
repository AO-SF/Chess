#!/usr/bin/env python3
# Writes the final position of each game of an opening book PGN as a FEN a line, for csim match's book=.
# usage: openings.py BOOK.pgn > book.fen     (needs python-chess)
import sys
import chess.pgn
seen = set()
with open(sys.argv[1]) as f:
	while (g := chess.pgn.read_game(f)) is not None:
		fen = g.end().board().fen()
		if fen not in seen:
			seen.add(fen)
			print(fen)
