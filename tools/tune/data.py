# Loading samples of ronitron's training data (bulletformat ChessBoard records, 32 bytes each: occupancy, piece
# nibbles, score, result, king squares). Everything is from the side to move's point of view: the side to move's
# pieces have colour bit 0, and when black is to move the board is mirrored vertically (square^56), so the side
# to move always plays up the board. score is ronitron's search score (sigmoid scale 340), result 2/1/0 =
# win/draw/loss for the side to move.
import numpy as np, os
from decode import load
DATA = os.environ.get('RONITRON_DATA', '/home/dan/Documents/Programming/ronitron/training/data/')

def prepare(files, per, seed=1):
	"""per positions from each file, as chunks of up to 250000 consecutive records at random offsets (the files
	are shuffled). Returns board (N,64: piece codes, 255 empty), score, result."""
	rng = np.random.default_rng(seed)
	B, S, R = [], [], []
	for f in files:
		n = os.path.getsize(DATA + f) // 32
		ch = min(per, 250000)
		for k in range(per // ch):
			off = int(rng.integers(0, n - ch))
			b, s, r = load(DATA + f, ch, off)
			B.append(b); S.append(s); R.append(r)
	return np.concatenate(B), np.concatenate(S), np.concatenate(R)

def sig(x):
	return 1 / (1 + np.exp(-x))
