#!/usr/bin/env python3
# Writes the evaluation's values for the C engine (engine.h's evalLoad) from the assembly's own tables, so that both use the
# same numbers: the piece-square tables, king zones and tempo from tables.s, and the pawn and king structure weights (what
# genstruct.py was given) from evalweights.json.
# usage: evalfile.py [CHESS_DIR] > FILE
import json, os, re, sys
root = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), '../..')
data, consts = {}, {}
for line in open(os.path.join(root, 'tables.s')):
	m = re.match(r'(db|dw) ([A-Za-z]+)\d* (.*)', line)
	if m:
		data.setdefault(m[2], []).extend(int(x) for x in m[3].split(','))
	m = re.match(r'const (\w+) (\d+)', line)
	if m:
		consts[m[1]] = int(m[2])
s16 = lambda x: x - 65536 if x > 32767 else x
T, base = data['evalTable'], [s16(x) for x in data['evalBaseTable']]
print('tempo', consts['EvalTempo'])
sq = [r * 16 + f for r in range(8) for f in range(8)]
z = data.get('kingZoneTable', [0] * 128)
print('zones', ' '.join('%d 0' % (z[s]) for s in sq))
print('setmap', ' '.join(str(s // 3) for s in data['setMapTable']))
for n in range(len(T) // 768):
	print('set', n)
	for t in range(1, 7):
		o = n * 768 + (t - 1) * 128
		print(' '.join('%d %d' % (T[o + s] + base[2 * t], T[o + s + 8] + base[2 * t + 1]) for s in sq))
for k, (mg, eg) in json.load(open(os.path.join(root, 'tools/evalweights.json')))['extras'].items():
	if mg or eg:
		print(k, mg, eg)
