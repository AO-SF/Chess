#!/usr/bin/env python3
# Endgame conversion test: the engine plays the winning side of random tablebase-won bare king positions at a
# fixed depth, through the bridge in the emulator; the defender plays the tablebase's best moves (keeps the draw
# if it can, else the longest DTZ). A game counts as converted if it ends in mate within the ply limit. Also
# counts the engine's moves that threw the win away (tablebase win -> draw).
# Sets: the pieces' letters, e.g. KBNK, KPPK (not in the default); KPKh is K+P v K with the bare king inside the
# pawn's square, so not a simple race.
# Needs python-chess and the Syzygy tables (SYZYGY=dir, default ~/Downloads/Syzygy3456).
# Usage: tests/endgames.py [--depth 3] [--games 16] [--plies 160] [--seed 1] [--jobs 3] [--engine ./chess]
#        [--sets KQK,KRK,KBBK,KBNK,KPK,KPKh]
import argparse, os, random, sys
from concurrent.futures import ThreadPoolExecutor
import chess, chess.engine, chess.syzygy

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ap = argparse.ArgumentParser()
ap.add_argument('--depth', type=int, default=3)
ap.add_argument('--games', type=int, default=16)
ap.add_argument('--plies', type=int, default=160)
ap.add_argument('--seed', type=int, default=1)
ap.add_argument('--jobs', type=int, default=3)
ap.add_argument('--engine', default=os.path.join(root, 'chess'))
ap.add_argument('--sets', default='KQK,KRK,KBBK,KBNK,KPK,KPKh')
ap.add_argument('-v', action='store_true', help='print each game')
args = ap.parse_args()
tbdir = os.environ.get('SYZYGY', os.path.expanduser('~/Downloads/Syzygy3456'))

PIECES = {'KQK': [chess.QUEEN], 'KRK': [chess.ROOK], 'KBBK': [chess.BISHOP, chess.BISHOP],
	'KBNK': [chess.BISHOP, chess.KNIGHT], 'KPK': [chess.PAWN], 'KPKh': [chess.PAWN],
	'KPPK': [chess.PAWN, chess.PAWN]}

def random_won(tb, rng, kind):
	"""A random position where the side with the pieces (random colour) is to move and wins (and isn't mated)."""
	while True:
		strong = rng.choice([chess.WHITE, chess.BLACK])
		b = chess.Board(None)
		sq = rng.sample(range(64), 2 + len(PIECES[kind]))
		b.set_piece_at(sq[0], chess.Piece(chess.KING, strong))
		b.set_piece_at(sq[1], chess.Piece(chess.KING, not strong))
		for s, p in zip(sq[2:], PIECES[kind]):
			b.set_piece_at(s, chess.Piece(p, strong))
		b.turn = strong
		if not b.is_valid() or b.is_game_over():
			continue
		if kind == 'KBBK' and len({chess.square_file(s) + chess.square_rank(s) & 1 for s in sq[2:]}) < 2:
			continue  # same coloured bishops can't mate
		if kind == 'KPKh':
			p = sq[2]
			promo = chess.square(chess.square_file(p), 7 if strong == chess.WHITE else 0)
			steps = min(5, abs(chess.square_rank(promo) - chess.square_rank(p)))
			if chess.square_distance(sq[1], promo) > steps:
				continue
		if tb.probe_wdl(b) == 2:
			return b

def defend(tb, b):
	"""The defender's move: the best WDL for it, then the longest DTZ."""
	best = None
	for m in b.legal_moves:
		b.push(m)
		if b.is_checkmate():
			key = (-3, 0)
		else:
			wdl = tb.probe_wdl(b)  # from the strong side's view now
			dtz = abs(tb.probe_dtz(b)) if wdl != 0 else 0
			key = (-wdl, dtz)
		b.pop()
		if best is None or key > best[0]:
			best = (key, m)
	return best[1]

def play(job):
	kind, start = job
	tb = chess.syzygy.open_tablebase(tbdir)
	eng = chess.engine.SimpleEngine.popen_uci([sys.executable, os.path.join(root, 'tools/bridge.py'), '--emu',
		'--engine', args.engine, '--book', ''])
	b = chess.Board(start)
	strong = b.turn
	throws = 0
	moves = []
	try:
		while not b.is_game_over(claim_draw=True) and len(moves) < args.plies:
			if b.turn == strong:
				won = tb.probe_wdl(b) == 2
				m = eng.play(b, chess.engine.Limit(depth=args.depth)).move
				moves.append(b.san(m))
				b.push(m)
				if won and not b.is_checkmate() and tb.probe_wdl(b) != -2:
					throws += 1
			else:
				m = defend(tb, b)
				moves.append(b.san(m))
				b.push(m)
	finally:
		eng.quit()
		tb.close()
	mated = b.is_checkmate()
	outcome = b.outcome(claim_draw=True)
	why = 'mate' if mated else (outcome.termination.name.lower() if outcome else 'ply limit')
	return kind, start, mated, len(moves), throws, why, ' '.join(moves)

rng = random.Random(args.seed)
tb = chess.syzygy.open_tablebase(tbdir)
jobs = [(kind, random_won(tb, rng, kind).fen()) for kind in args.sets.split(',') for _ in range(args.games)]
tb.close()
stats = {}
with ThreadPoolExecutor(args.jobs) as pool:
	for kind, start, mated, n, throws, why, line in pool.map(play, jobs):
		s = stats.setdefault(kind, [0, 0, 0, 0, {}])
		s[0] += 1
		s[1] += mated
		s[2] += n if mated else 0
		s[3] += throws
		s[4][why] = s[4].get(why, 0) + 1
		if args.v:
			print('%s %s: %s in %d plies, %d throws: %s' % (kind, start, why, n, throws, line), flush=True)
for kind, (games, mates, plies, throws, whys) in stats.items():
	print('%-5s mated %2d/%d (average %s plies), win thrown away %d times; %s' % (kind, mates, games,
		'%.0f' % (plies / mates) if mates else '-', throws, ', '.join('%s %d' % kv for kv in sorted(whys.items()))))
