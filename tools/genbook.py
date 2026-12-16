#!/usr/bin/env python3
# Generates the opening book (book.bin) for the engine. The book is a tree grown best first from the start position:
# at each position a stronger UCI engine that supports MultiPV (e.g. Stockfish) scores its best moves, and the
# moves within MARGIN centipawns of the best are kept, at most BREADTH[ply] of them (the last value for later plies). Each kept move takes an equal share of
# the position's weight (the start position has 1), and the heaviest positions are expanded first, until ENTRIES
# moves are in the book or MAXPLY is reached. The book holds (key, move) pairs: key is the engine's own 16 bit
# hash of the position (read from its 'd' command, so the two always agree), move is from<<8|to in 0x88 squares.
# Needs python-chess.
# Usage: tools/genbook.py ENGINE [--entries N] [--time S] [--margin CP] [--breadth N,N,...] [--maxply N] [--workers N]
#   (writes book.bin, which goes on the board's SD card as /media/sd/extras/chessbk.bin: see book.s)

import argparse, heapq, os, queue, subprocess, sys, threading
from concurrent.futures import ThreadPoolExecutor
import chess, chess.engine

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
aos = os.environ.get('AOS', '/home/dan/Documents/Programming/ArduinoOS')

ap = argparse.ArgumentParser()
ap.add_argument('engine')
ap.add_argument('--entries', type=int, default=700)
ap.add_argument('--time', type=float, default=0.3)
ap.add_argument('--margin', type=int, default=30)
ap.add_argument('--breadth', default='3,3,2,2,2,2,1')
ap.add_argument('--maxply', type=int, default=16)
ap.add_argument('--workers', type=int, default=10)
args = ap.parse_args()
breadth = [int(x) for x in args.breadth.split(',')]

engines = queue.Queue()
for i in range(args.workers):
	engines.put(chess.engine.SimpleEngine.popen_uci(args.engine, cwd=os.path.dirname(os.path.abspath(args.engine))))

for e in list(engines.queue):
	e.configure({'Threads': 1, 'Hash': 64})

def ranked(board):
	# [(score for the side to move, move)], best first
	e = engines.get()
	try:
		infos = e.analyse(board, chess.engine.Limit(time=args.time), multipv=max(breadth) + 2)
	finally:
		engines.put(e)
	return [(i['score'].relative.score(mate_score=100000), i['pv'][0].uci()) for i in infos if 'pv' in i]

# Expand the heaviest WORKERS positions at a time (in parallel), until the book is full
pool = ThreadPoolExecutor(args.workers)
book = {}  # epd -> kept moves
heap = [(-1.0, 0, 0, chess.Board().fen())]
count = 0
n = 0
while heap and count < args.entries:
	batch = []
	while heap and len(batch) < args.workers:
		weight, ply, _, fen = heapq.heappop(heap)
		board = chess.Board(fen)
		if board.epd() in book or ply >= args.maxply or board.is_game_over() or any(board.epd() == b.epd() for w, p, b in batch):
			continue
		batch.append((weight, ply, board))
	for (weight, ply, board), r in zip(batch, pool.map(lambda x: ranked(x[2]), batch)):
		kept = [m for s, m in r if s >= r[0][0] - args.margin][:breadth[min(ply, len(breadth) - 1)]]
		book[board.epd()] = kept
		count += len(kept)
		print('%5d ply %2d weight %.4f %s: %s' % (count, ply, -weight, board.epd(),
			' '.join('%s %d' % (m, s) for s, m in r)), file=sys.stderr, flush=True)
		for m in kept:
			b = board.copy()
			b.push_uci(m)
			n += 1
			heapq.heappush(heap, (weight / len(kept), ply + 1, n, b.fen()))
pool.shutdown()
while not engines.empty():
	engines.get().quit()

# the engine's keys for the book's positions
epds = list(book)
script = ''.join('position fen %s 0 1\nd\n' % epd for epd in epds) + 'quit\n'
out = subprocess.run([os.path.join(aos, 'bin/aosf-emu'), os.path.join(root, 'chess')], input=script.encode(),
	stdout=subprocess.PIPE).stdout.decode()
keys = [int(l.split(' key ')[1]) for l in out.splitlines() if ' key ' in l]
assert len(keys) == len(epds), (len(keys), len(epds))

def sq88(name):
	s = chess.parse_square(name)
	return (s >> 3) * 16 + (s & 7)

entries = set()
clashes = 0
byKey = {}
for epd, key in zip(epds, keys):
	if key in byKey and byKey[key] != epd:
		clashes += 1  # two book positions with one key: both sets of moves stay (each is checked to be legal)
	byKey[key] = epd
	for m in book[epd]:
		entries.add((key, sq88(m[:2]) << 8 | sq88(m[2:4])))
entries = sorted(entries)
print('%d positions, %d entries, %d key clashes' % (len(epds), len(entries), clashes), file=sys.stderr)

# book.bin (see book.s): an index of 32 words, the first key of each block of 32 entries (65535 past the last),
# then the 4 byte entries, [key][move], big endian, sorted by key
assert len(entries) <= 1024
with open(os.path.join(root, 'book.bin'), 'wb') as f:
	index = [entries[i][0] for i in range(0, len(entries), 32)]
	for k in index + [65535] * (32 - len(index)):
		f.write(k.to_bytes(2, 'big'))
	for k, m in entries:
		f.write(k.to_bytes(2, 'big') + m.to_bytes(2, 'big'))
print('wrote book.bin: %d moves for %d positions, chosen by %s at %g s a position, within %d cp of the best' % (
	len(entries), len(epds), os.path.basename(args.engine), args.time, args.margin), file=sys.stderr)
