# Decodes bulletformat ChessBoard records into a dense board array.
import numpy as np, sys
DT = np.dtype([('occ','<u8'),('pcs','u1',16),('score','<i2'),('result','u1'),('ksq','u1'),('oksq','u1'),('extra','u1',3)])
def load(path, n, offset=0):
	a = np.fromfile(path, dtype=DT, count=n, offset=offset*32)
	N = len(a)
	board = np.full((N,64), 255, np.uint8)
	occ = a['occ']
	cnt = np.zeros(N, np.int64)
	rows = np.arange(N)
	for sq in range(64):
		bit = ((occ >> np.uint64(sq)) & np.uint64(1)).astype(bool)
		idx = cnt[bit]
		byte = a['pcs'][rows[bit], idx // 2]
		nib = (byte >> (4 * (idx % 2)).astype(np.uint8)) & 15
		board[bit, sq] = nib
		cnt += bit
	return board, a['score'].astype(np.float32), a['result'].astype(np.float32)
if __name__ == '__main__':
	b, s, r = load(sys.argv[1], 200000)
	for c in (0, 8):
		pawns = (b == (0 | c))
		ranks = np.bincount(np.nonzero(pawns)[1] // 8, minlength=8)
		print('colour', c, 'pawn ranks', ranks)
	print('score mean', s.mean(), 'result dist', np.bincount(r.astype(int)))
	print('kings colour0 rank dist', np.bincount(np.nonzero(b == 5)[1] // 8, minlength=8))
	# correlation of score with result
	print('mean score by result', [s[r == k].mean() for k in range(3)])
