#!/usr/bin/env python3
# State regression tests, in the emulator, against python-chess:
# 1. The search leaves the position as it found it: the 'd' summary line (score, phase, structure, hash key...)
#    is the same before and after 'go depth 3', for random positions rich in captures and promotions.
# 2. The incrementally kept state matches a fresh setup: 'position fen F moves ...' (made with makeMove) gives
#    the same summary as 'position fen' of the resulting position (en passant squares aside, which python-chess
#    leaves out of FENs when no capture is possible).
# Usage: tests/state.py [positions] [seed]   (needs python-chess: set PY in tests/run)
import os, random, re, subprocess, sys
import chess
here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
emu = os.path.join(os.environ.get('AOS', '/home/dan/Documents/Programming/ArduinoOS'), 'bin/aosf-emu')
n = int(sys.argv[1]) if len(sys.argv) > 1 else 300
rng = random.Random(int(sys.argv[2]) if len(sys.argv) > 2 else 7)

def randomPlay(b, plies, capBias):
	moves = []
	for _ in range(plies):
		ms = list(b.legal_moves)
		if not ms:
			break
		caps = [m for m in ms if b.is_capture(m) or m.promotion]
		m = rng.choice(caps if caps and rng.random() < capBias else ms)
		moves.append(m.uci())
		b.push(m)
	return moves

def run(script):
	out = subprocess.run([emu, os.path.join(here, 'chess')], input=script.encode(), stdout=subprocess.PIPE).stdout.decode()
	return [l for l in out.splitlines() if l.startswith('side')]

fails = 0
# 1: search leaves the position unchanged
fens = ['4k3/1P6/8/8/8/8/6p1/4K2B w - - 0 1', '2b1k3/1P6/8/8/8/8/6p1/4KB2 b - - 0 1',
	'r1b1kb1r/pP3ppp/8/8/8/8/PPPB1PpP/RN2KB1R w KQkq - 0 1']
while len(fens) < n // 2:
	b = chess.Board()
	randomPlay(b, rng.randint(10, 80), 0.5)
	if not b.is_game_over():
		fens.append(b.fen())
lines = run(''.join('position fen %s\nd\ngo depth 3\nd\n' % f for f in fens))
bad = [f for i, f in enumerate(fens) if lines[2 * i] != lines[2 * i + 1]] if len(lines) == 2 * len(fens) else fens
print('search leaves the position: %d positions, %d bad' % (len(fens), len(bad)))
for f in bad[:3]:
	print('  ' + f)
fails += len(bad)
# 2: incremental state = fresh setup
cases = []
while len(cases) < n // 2:
	b = chess.Board()
	randomPlay(b, rng.randint(0, 40), 0.3)
	if b.is_game_over():
		continue
	start = b.fen()
	moves = randomPlay(b, rng.randint(1, 7), 0.7)
	if moves:
		cases.append((start, moves, b.fen()))
lines = [re.sub(r' ep \d+', '', l) for l in run(''.join('position fen %s moves %s\nd\nposition fen %s\nd\n' % (s, ' '.join(m), e) for s, m, e in cases))]
bad = [c for i, c in enumerate(cases) if lines[2 * i] != lines[2 * i + 1]] if len(lines) == 2 * len(cases) else cases
print('incremental state: %d sequences, %d bad' % (len(cases), len(bad)))
for s, m, e in bad[:3]:
	print('  %s moves %s' % (s, ' '.join(m)))
fails += len(bad)
sys.exit(1 if fails else 0)
