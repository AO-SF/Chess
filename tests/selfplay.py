#!/usr/bin/env python3
# Plays games through the UCI bridge (emulator by default) with python-chess as the GUI: checks that the
# engine's moves are legal and the protocol holds up over whole games. Needs python-chess.
# Usage: tests/selfplay.py [games] [depth] [bridge args...]   e.g. tests/selfplay.py 4 2 --kernel
# Plays the engine against a random mover (alternating colours) and reports the results.
import os, random, sys
import chess, chess.engine

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
games = int(sys.argv[1]) if len(sys.argv) > 1 else 4
depth = int(sys.argv[2]) if len(sys.argv) > 2 else 2
bridgeArgs = sys.argv[3:] or ['--emu']
rng = random.Random(1)

engine = chess.engine.SimpleEngine.popen_uci([sys.executable, os.path.join(root, 'tools/bridge.py')] + bridgeArgs)
score = 0
for g in range(games):
	board = chess.Board()
	engineWhite = (g % 2 == 0)
	while not board.is_game_over(claim_draw=True) and board.fullmove_number < 150:
		if board.turn == (chess.WHITE if engineWhite else chess.BLACK):
			result = engine.play(board, chess.engine.Limit(depth=depth))
			if result.move not in board.legal_moves:
				print('ILLEGAL move %s in %s' % (result.move, board.fen()))
				sys.exit(1)
			board.push(result.move)
		else:
			board.push(rng.choice(list(board.legal_moves)))
	res = board.result(claim_draw=True)
	won = (res == '1-0' and engineWhite) or (res == '0-1' and not engineWhite)
	score += 1 if won else (0.5 if res == '1/2-1/2' or res == '*' else 0)
	outcome = board.outcome(claim_draw=True)
	print('game %d: engine %s, %s in %d moves (%s)' % (g + 1, 'white' if engineWhite else 'black', res, board.fullmove_number, outcome.termination.name if outcome else 'move limit'))
engine.quit()
print('engine scored %g/%d against a random mover' % (score, games))
