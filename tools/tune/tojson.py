# Converts a gn.py fit (npz) into tools/evalweights.json for gentables.py: piece-square values (material
# included) for each phase, white's point of view, a1..h8, scaled (the fit is in ronitron's units).
# usage: tojson.py FIT.npz OUT.json [scale] [source text]
import numpy as np, json, sys
d = np.load(sys.argv[1])
scale = float(sys.argv[3]) if len(sys.argv) > 3 else 0.5
w = d['w']; F = int(d['F'])
out = {'mg': {}, 'eg': {}, 'source': sys.argv[4] if len(sys.argv) > 4 else sys.argv[1], 'scale': scale,
	'extras': {}}
for t, n in enumerate('PNBRQK'):
	out['mg'][n] = [round(x * scale) for x in w[t * 64:(t + 1) * 64]]
	out['eg'][n] = [round(x * scale) for x in w[F + t * 64:F + (t + 1) * 64]]
for i, k in enumerate(d['keys']):
	out['extras'][str(k)] = [round(w[384 + i] * scale), round(w[F + 384 + i] * scale)]
out['tempo'] = round(w[-1] * scale)
json.dump(out, open(sys.argv[2], 'w'), indent=None)
for ph in ('mg', 'eg'):
	print(ph)
	for n in 'PNBRQK':
		v = out[ph][n]
		print(' ', n, ' '.join('%5d' % x for x in v[56:64]), '...', ' '.join('%5d' % x for x in v[0:8]))
