#!/usr/bin/env python3
# Checks that the C engine (tools/csim) searches exactly the tree the assembly does: the same scores, node counts, PVs,
# RAM figures and moves, in the emulator, for random positions of several kinds (openings to bare king endings, some
# with a move history, which brings in repetitions) and several limits (depth, nodes, and a low RamLimit).
# Usage: tests/csim.py [positions] [seed] [engine] [param=value...]   (needs python-chess: set PY in tests/run)
# (param: given to the C engine only, e.g. eval=FILE for an engine built with other weights)
import os, random, re, subprocess, sys, tempfile
import chess
here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
emu = os.path.join(os.environ.get('AOS', '/home/dan/Documents/Programming/ArduinoOS'), 'bin/aosf-emu')
args = [a for a in sys.argv[1:] if '=' not in a]
params = [a for a in sys.argv[1:] if '=' in a]
n = int(args[0]) if args else 300
rng = random.Random(int(args[1]) if len(args) > 1 else 1)
engine = args[2] if len(args) > 2 else os.path.join(here, 'chess')
tmp = tempfile.mkdtemp()
csim = os.path.join(tmp, 'csim')
subprocess.run(['gcc', '-O2', '-march=native', '-o', csim, os.path.join(here, 'tools/csim/main.c'), '-lm', '-lpthread'], check=True)
if not any(p.startswith('eval=') for p in params):
	with open(os.path.join(tmp, 'eval'), 'w') as f:
		subprocess.run([sys.executable, os.path.join(here, 'tools/csim/evalfile.py'), here], stdout=f, check=True)
	params.append('eval=' + os.path.join(tmp, 'eval'))

def walk(b, plies, bias):
	for _ in range(plies):
		ms = list(b.legal_moves)
		if not ms:
			break
		caps = [m for m in ms if b.is_capture(m) or m.promotion]
		b.push(rng.choice(caps if caps and rng.random() < bias else ms))

def endgame():
	# a few random pieces, often against a bare king
	while True:
		b = chess.Board(None)
		sq = rng.sample(range(64), 8)
		b.set_piece_at(sq[0], chess.Piece(chess.KING, True)); b.set_piece_at(sq[1], chess.Piece(chess.KING, False))
		strong = rng.random() < 0.5
		for k in range(rng.randint(1, 5)):
			t = rng.choice([1, 1, 1, 2, 3, 4, 5])
			if t == 1 and sq[2 + k] // 8 in (0, 7):
				continue
			b.set_piece_at(sq[2 + k], chess.Piece(t, strong if rng.random() < 0.8 else not strong))
		b.turn = rng.random() < 0.5
		if b.is_valid() and any(b.legal_moves):
			return b

script = ''
cases = []
while len(cases) < n:
	kind = rng.random()
	if kind < 0.3:
		b = endgame()
	else:
		b = chess.Board()
		walk(b, rng.randint(0, 120), rng.choice([0, 0.1, 0.4]))
	start = b.fen()
	hist = chess.Board(start)
	if rng.random() < 0.4:  # some moves, with shuffling to and fro
		for _ in range(rng.randint(1, 12)):
			last = hist.move_stack[-2] if len(hist.move_stack) > 1 else None
			back = chess.Move(last.to_square, last.from_square) if last else None
			ms = list(hist.legal_moves)
			if not ms:
				break
			hist.push(back if back in ms and rng.random() < 0.6 else rng.choice(ms))
	pieces = len(hist.piece_map())
	r = rng.random()
	deep = 6 if pieces <= 5 else 5 if pieces <= 12 else 4
	go = 'nodes %d' % rng.randint(1, 3000) if r < 0.3 else 'depth %d' % rng.randint(1, deep)
	ram = rng.choice([1500, 1500, 1000, 1200, 1900])
	mv = ' '.join(m.uci() for m in hist.move_stack)
	cases.append((ram, start + (' moves ' + mv if mv else ''), go))

def run(cmd, text):
	out = subprocess.run(cmd, input=text.encode(), stdout=subprocess.PIPE).stdout.decode()
	res, cur = [], []
	for l in out.splitlines():
		if l.startswith(('info', 'bestmove')):
			cur.append(re.sub(r' time \d+', '', l))
			if l.startswith('bestmove'):
				res.append(cur); cur = []
	return res
a = run([emu, engine], ''.join('setoption name RamLimit value %d\nposition fen %s\ngo %s\n' % c for c in cases) + 'quit\n')
c = run([csim] + params, ''.join('ramLimit %d\nposition fen %s\ngo %s\n' % c for c in cases) + 'quit\n')
bad = [i for i in range(n) if i >= len(a) or i >= len(c) or a[i] != c[i]]
nodes = sum(int(re.search(r'nodes (\d+)', r[-3])[1]) for r in a)
print('C engine against the assembly: %d searches, %d nodes, %d differ' % (n, nodes, len(bad)))
for i in bad[:3]:
	print('  RamLimit %d, position fen %s, go %s' % cases[i])
	for x, y in zip(a[i] if i < len(a) else [], c[i] if i < len(c) else []):
		if x != y:
			print('    asm: %s\n    C:   %s' % (x, y)); break
sys.exit(1 if bad else 0)
