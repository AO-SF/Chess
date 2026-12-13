#!/usr/bin/env python3
# Randomised perft test: plays random games with python-chess, and checks the engine's perft counts (run in the
# ArduinoOS emulator) for positions along them. Needs python-chess (pip install chess).
# Usage: tests/perftrandom.py [games] [depth] [seed]   (defaults 20 2 1)
import os, random, subprocess, sys
import chess

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
aos = os.environ.get('AOS', '/home/dan/Documents/Programming/ArduinoOS')
games = int(sys.argv[1]) if len(sys.argv) > 1 else 20
depth = int(sys.argv[2]) if len(sys.argv) > 2 else 2
rng = random.Random(int(sys.argv[3]) if len(sys.argv) > 3 else 1)

def perft(b, d):
	if d == 0:
		return 1
	if d == 1:
		return b.legal_moves.count()
	n = 0
	for m in b.legal_moves:
		b.push(m)
		n += perft(b, d - 1)
		b.pop()
	return n

positions = []
for g in range(games):
	b = chess.Board()
	for ply in range(rng.randint(10, 120)):
		moves = list(b.legal_moves)
		if not moves:
			break
		# prefer captures, promotions and castling now and then, to reach interesting positions
		special = [m for m in moves if b.is_capture(m) or m.promotion or b.is_castling(m)]
		b.push(rng.choice(special if special and rng.random() < 0.3 else moves))
		if rng.random() < 0.15 and not b.is_game_over():
			positions.append(b.fen())
	if not b.is_game_over():
		positions.append(b.fen())

subprocess.run([os.path.join(root, 'build.sh')], check=True, stdout=subprocess.DEVNULL)
script = ''.join('position fen %s\nperft %d\n' % (f, depth) for f in positions) + 'quit\n'
out = subprocess.run([os.path.join(aos, 'bin/aosf-emu'), os.path.join(root, 'chess')], input=script.encode(),
	stdout=subprocess.PIPE).stdout.decode()
got = [int(l.split(':')[1]) for l in out.splitlines() if l.startswith('Nodes searched')]
fails = 0
for i, fen in enumerate(positions):
	expected = perft(chess.Board(fen), depth)
	g = got[i] if i < len(got) else None
	if g != expected:
		fails += 1
		print('FAIL %s depth %d: got %s expected %d' % (fen, depth, g, expected))
print('%d positions, %d failed' % (len(positions), fails))
sys.exit(1 if fails else 0)
