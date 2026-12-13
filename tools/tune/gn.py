# Gauss-Newton fit of a tapered linear eval (Texel style) on ronitron data, with optional extra features.
# Minimises sum (sig(ev/340) - target)^2 + ridge*|w - prior|^2, target = (1-lam)*sig(score/340) + lam*result/2.
# usage: gn.py OUT.npz [--lam 0.25] [--per N] [--extras a,b|all] [--notaper] [--iters 6] [--ridge 1e-6] [--tie 1e-4]
# (ridge pulls values towards plain material, tie pulls each middle game value towards its end game value)
import numpy as np, time, argparse, json
from data import prepare, sig
from features import extra_feats, EXTRAS
PHASEW = np.array([0,1,1,2,4,0], np.float64)
MAT = [100, 320, 330, 500, 900, 0]

def build(per, seed, names, notaper, files):
	board, score, result = prepare(files, per, seed)
	N = len(board)
	pos, sq = np.nonzero(board != 255)
	pc = board[pos, sq].astype(np.int64)
	opp = (pc & 8) > 0; typ = pc & 7
	idx = typ * 64 + np.where(opp, sq ^ 56, sq)
	sign = np.where(opp, -1.0, 1.0)
	ph = np.minimum(np.bincount(pos, weights=PHASEW[typ], minlength=N), 24) / 24
	if notaper: ph[:] = 1
	keys, X = extra_feats(board, names)
	return N, pos, idx, sign, ph, keys, X, score, result

def main():
	ap = argparse.ArgumentParser()
	ap.add_argument('out'); ap.add_argument('--lam', type=float, default=0.25)
	ap.add_argument('--per', type=int, default=500000); ap.add_argument('--extras', default='')
	ap.add_argument('--notaper', action='store_true'); ap.add_argument('--iters', type=int, default=6)
	ap.add_argument('--ridge', type=float, default=1e-3); ap.add_argument('--seed', type=int, default=1)
	ap.add_argument('--chunk', type=int, default=8000)
	ap.add_argument('--tie', type=float, default=0, help='penalty on mg-eg differences (relative, like --ridge)')
	a = ap.parse_args()
	names = EXTRAS if a.extras == 'all' else [x for x in a.extras.split(',') if x]
	t0 = time.time()
	files = ['gen009.bin', 'gen010.bin', 'gen011.bin']
	N, pos, idx, sign, ph, keys, X, score, result = build(a.per, a.seed, names, a.notaper, files)
	nE = len(keys); F = 384 + nE; D = 2 * F + 1  # mg cols, eg cols, tempo
	target = (1 - a.lam) * sig(score / 340) + a.lam * result / 2
	hold = np.arange(N) >= int(N * 0.95)
	print('loaded', N, keys, int(time.time() - t0), 's', flush=True)
	prior = np.zeros(D)
	prior[:384] = np.repeat(MAT, 64); prior[F:F + 384] = np.repeat(MAT, 64)
	w = prior.copy()
	starts = np.searchsorted(pos, np.arange(N + 1))
	def evals(w):
		mg, eg = w[:F], w[F:2 * F]
		ev = np.bincount(pos, weights=sign * (ph[pos] * mg[idx] + (1 - ph[pos]) * eg[idx]), minlength=N) + w[-1]
		if nE: ev += (X @ mg[384:]) * ph + (X @ eg[384:]) * (1 - ph)
		return ev
	def dense(r0, r1):
		n = r1 - r0
		s, e = starts[r0], starts[r1]
		lp = pos[s:e] - r0
		M = np.bincount(lp * D + idx[s:e], weights=sign[s:e] * ph[pos[s:e]], minlength=n * D)
		M += np.bincount(lp * D + F + idx[s:e], weights=sign[s:e] * (1 - ph[pos[s:e]]), minlength=n * D)
		M = M.reshape(n, D)
		if nE:
			M[:, 384:F] = X[r0:r1] * ph[r0:r1, None]
			M[:, F + 384:2 * F] = X[r0:r1] * (1 - ph[r0:r1, None])
		M[:, -1] = 1
		return M
	ntr = int((~hold).sum())
	for it in range(a.iters + 1):
		ev = evals(w); pr = sig(ev / 340); r = target - pr
		print(it, 'train %.6f hold %.6f' % ((r[~hold] ** 2).mean(), (r[hold] ** 2).mean()), int(time.time() - t0), 's', flush=True)
		if it == a.iters: break
		s = pr * (1 - pr) / 340
		A = np.zeros((D, D)); b = np.zeros(D)
		for r0 in range(0, ntr, a.chunk):
			r1 = min(ntr, r0 + a.chunk)  # training rows are the first ntr
			M = dense(r0, r1)
			Ms = M * s[r0:r1, None]
			A += Ms.T @ Ms
			b += Ms.T @ r[r0:r1]
		lamR = a.ridge * ntr * (s.mean() ** 2)
		A[np.diag_indices(D)] += lamR
		b -= lamR * (w - prior)
		# tie each middle game value to its end game value: values that are rare in one phase follow the other
		mu = a.tie * ntr * (s.mean() ** 2)
		if mu:
			i = np.arange(F); j = F + i
			A[i, i] += mu; A[j, j] += mu; A[i, j] -= mu; A[j, i] -= mu
			dlt = w[i] - w[j]
			b[i] -= mu * dlt; b[j] += mu * dlt
		w = w + np.linalg.solve(A, b)
	np.savez(a.out, w=w, F=F, keys=np.array(keys), hold=(r[hold] ** 2).mean(), lam=a.lam)
	print('done', int(time.time() - t0), 's tempo %.1f' % w[-1])
	for i, k in enumerate(keys):
		print('  %-12s mg %7.1f eg %7.1f' % (k, w[384 + i], w[F + 384 + i]))
	freq = np.bincount(idx, minlength=384).astype(float)
	for t, n in enumerate('PNBRQK'):
		f = freq[t*64:(t+1)*64]; f = f / f.sum()
		print('  %s  mg avg %7.1f  eg avg %7.1f  (by frequency)' % (n, (w[t*64:(t+1)*64] * f).sum(), (w[F+t*64:F+(t+1)*64] * f).sum()))
main()
