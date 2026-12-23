#!/usr/bin/env python3
# Converts an evaluation file (fit.c's output, evalfile.py's format) into tools/evalweights.json, for
# gentables.py and genstruct.py (then run tools/regen.sh).  usage: tojson.py EVAL OUT.json [source text]
import json, sys
w = open(sys.argv[1]).read().split(); i = 0
o = {'mg': {}, 'eg': {}, 'source': sys.argv[3] if len(sys.argv) > 3 else sys.argv[1], 'scale': 1, 'extras': {}}
while i < len(w):
	n = w[i]; i += 1
	if n == 'tempo': o['tempo'] = int(w[i]); i += 1
	elif n == 'zones':
		if any(x != '0' for x in w[i + 1:i + 128:2]): sys.exit('mirrored king zones are not supported')
		o['zones'] = [int(x) for x in w[i:i + 128:2]]
		i += 128
	elif n == 'setmap': o['setmap'] = [int(x) for x in w[i:i + 32]]; i += 32
	elif n == 'set':
		i += 1; o.setdefault('sets', []).append({'mg': {}, 'eg': {}})
		for t in 'BRQPNK':
			v = [int(x) for x in w[i:i + 128]]; i += 128
			o['sets'][-1]['mg'][t], o['sets'][-1]['eg'][t] = v[::2], v[1::2]
	else: o['extras'][n] = [int(w[i]), int(w[i + 1])]; i += 2
o['mg'], o['eg'] = o['sets'][0]['mg'], o['sets'][0]['eg']
json.dump(o, open(sys.argv[2], 'w'))
