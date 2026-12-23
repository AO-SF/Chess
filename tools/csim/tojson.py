#!/usr/bin/env python3
# Converts an evaluation file (fit.c's output, evalfile.py's format; one set of tables) into tools/evalweights.json, for
# gentables.py and genstruct.py (then run tools/regen.sh).  usage: tojson.py EVAL OUT.json [source text]
import json, sys
w = open(sys.argv[1]).read().split(); i = 0
o = {'mg': {}, 'eg': {}, 'source': sys.argv[3] if len(sys.argv) > 3 else sys.argv[1], 'scale': 1, 'extras': {}}
while i < len(w):
	n = w[i]; i += 1
	if n == 'tempo': o['tempo'] = int(w[i]); i += 1
	elif n == 'zones':
		if any(x != '0' for x in w[i:i + 128]): sys.exit('king zones are not supported')
		i += 128
	elif n == 'set':
		if w[i] != '0': sys.exit('one set of tables only')
		i += 1
		for t in 'BRQPNK':
			v = [int(x) for x in w[i:i + 128]]; i += 128
			o['mg'][t], o['eg'][t] = v[::2], v[1::2]
	else: o['extras'][n] = [int(w[i]), int(w[i + 1])]; i += 2
json.dump(o, open(sys.argv[2], 'w'))
