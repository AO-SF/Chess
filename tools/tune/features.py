# Candidate evaluation terms beyond piece-square values, computed with numpy over decoded boards (see data.py),
# for gn.py to measure. Each is a count for the side to move minus the same count for the opponent.
import numpy as np
EXTRAS = ['bishoppair', 'doubled', 'isolated', 'passed', 'rookopen', 'rooksemi', 'shield', 'kingopen', 'connected', 'backward']

def side_feats(board, own, opp, names):
	# board: (N,64) codes in the frame where 'own' moves up the board. own/opp: colour offsets (0/8).
	N = len(board)
	b = board.reshape(N, 8, 8)  # [rank, file]
	P = b == own; E = b == opp + 0
	cols = {}
	pf = P.sum(1)  # (N,8) pawns per file
	ef = E.sum(1)
	if 'bishoppair' in names:
		cols['bishoppair'] = ((b == own + 2).sum((1, 2)) >= 2).astype(np.float32)
	if 'doubled' in names:
		cols['doubled'] = np.maximum(pf - 1, 0).sum(1).astype(np.float32)
	adj = np.zeros_like(pf)
	adj[:, 1:] += pf[:, :-1]; adj[:, :-1] += pf[:, 1:]
	if 'isolated' in names:
		cols['isolated'] = (pf * (adj == 0)).sum(1).astype(np.float32)
	if 'passed' in names or 'backward' in names:
		# enemy pawns ahead (higher rank) on the same or adjacent files
		Ecum = np.flip(np.cumsum(np.flip(E, 1), 1), 1)  # Ecum[r] = enemy pawns at ranks >= r
		ahead = np.zeros_like(Ecum)
		ahead[:, :-1] = Ecum[:, 1:]  # ranks > r
		blk = ahead.copy()
		blk[:, :, 1:] += ahead[:, :, :-1]; blk[:, :, :-1] += ahead[:, :, 1:]
		passed = P & (blk == 0)
		if 'passed' in names:
			for r in range(1, 7):
				cols['passed%d' % (r + 1)] = passed[:, r, :].sum(1).astype(np.float32)
	if 'rookopen' in names or 'rooksemi' in names:
		R = (b == own + 3)
		rf = R.sum(1)
		if 'rookopen' in names:
			cols['rookopen'] = (rf * ((pf == 0) & (ef == 0))).sum(1).astype(np.float32)
		if 'rooksemi' in names:
			cols['rooksemi'] = (rf * ((pf == 0) & (ef > 0))).sum(1).astype(np.float32)
	if 'shield' in names or 'kingopen' in names:
		K = (b == own + 5)
		kr = K.any(2).argmax(1); kf = K.any(1).argmax(1)
		sh = np.zeros(N, np.float32); ko = np.zeros(N, np.float32)
		rows = np.arange(N)
		for df in (-1, 0, 1):
			f = kf + df
			ok = (f >= 0) & (f < 8)
			fc = np.clip(f, 0, 7)
			for dr in (1, 2):
				r = np.clip(kr + dr, 0, 7)
				sh += ok & (kr + dr < 8) & P[rows, r, fc]
			ko += ok & (pf[rows, fc] == 0)
		if 'shield' in names: cols['shield'] = sh
		if 'kingopen' in names: cols['kingopen'] = ko
	if 'connected' in names:
		# pawns defended by a pawn
		d = np.zeros_like(P)
		d[:, 1:, 1:] |= P[:, :-1, :-1]; d[:, 1:, :-1] |= P[:, :-1, 1:]
		cols['connected'] = (P & d).sum((1, 2)).astype(np.float32)
	if 'backward' in names:
		# crude: pawn with no friendly pawn on adjacent files at the same or lower rank, and not passed
		Pcum = np.cumsum(P, 1)  # own pawns at ranks <= r
		sup = np.zeros_like(Pcum)
		sup[:, :, 1:] += Pcum[:, :, :-1]; sup[:, :, :-1] += Pcum[:, :, 1:]
		cols['backward'] = (P & (sup == 0) & (adj[:, None, :] > 0) & ~passed).sum((1, 2)).astype(np.float32)
	return cols

def extra_feats(board, names):
	if not names: return [], None
	own = side_feats(board, 0, 8, names)
	# the opponent's view: mirror vertically and swap colours
	fl = board.reshape(-1, 8, 8)[:, ::-1, :].reshape(-1, 64)
	sw = np.where(fl == 255, 255, fl ^ 8).astype(np.uint8)
	opp = side_feats(sw, 0, 8, names)
	keys = sorted(own)
	return keys, np.stack([own[k] - opp[k] for k in keys], 1)

