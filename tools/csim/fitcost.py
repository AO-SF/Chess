#!/usr/bin/env python3
# Fits costs.txt, the C engine's cost model (the board time of each kind of work it counts, in us): runs fixed depth searches
# of the positions in FENS in the emulator with its board clock and in the C engine, and solves for the costs that
# explain the times (non-negative least squares on the relative errors; a tenth of the positions is kept back to check).
# usage: fitcost.py ENGINE CSIM EVAL FENS > costs.txt     (needs numpy)
import os, re, subprocess, sys
import numpy as np
from concurrent.futures import ThreadPoolExecutor
engine, csim, evalf, fens = sys.argv[1:5]
here = os.path.dirname(os.path.abspath(__file__))
emu = os.path.join(os.environ.get('AOS', '/home/dan/Documents/Programming/ArduinoOS'), 'bin/aosf-emu')
names = re.findall(r'X\((\w+)\)', re.search(r'define COUNTERS\(X\)(.*?)enum', open(os.path.join(here, 'engine.h')).read(), re.S)[1])
cmds = ['position fen %s\ngo depth %d\n' % (f.strip(), 1 + i % 4) for i, f in enumerate(open(fens))]
def run(part, cmd, **k):
	return subprocess.run(cmd, input=(''.join(part) + 'quit\n').encode(), stdout=subprocess.PIPE, **k).stdout.decode()
# (two emulators at a time, or JOBS)
jobs = int(os.environ.get('JOBS', 2))
split = [cmds[len(cmds) * i // jobs:len(cmds) * (i + 1) // jobs] for i in range(jobs)]
with ThreadPoolExecutor(jobs) as ex:
	asm = ''.join(ex.map(lambda part: run(part, [emu, '--board-clock', engine]), split))
sim = run(cmds, [csim, 'eval=' + evalf], env=dict(os.environ, COUNTERS='1'))
total = lambda out: np.array([[int(x) for x in m] for m in re.findall(r'^info nodes (\d+) time (\d+)', out, re.M)], float)
nt = total(asm)
assert (nt[:, 0] == total(sim)[:, 0]).all(), 'the engines searched different trees'
c = np.array([[int(x) for x in l.split()[1:]] for l in sim.splitlines() if l.startswith('counters')], float)
t = nt[:, 1]
ok = (nt[:, 0] < 2500) & (t > 500)  # (the clock wraps at 65 s, and moves in 16 ms steps)
t, c = t[ok], c[ok]
w = 1 / t
hold = np.arange(len(t)) % 10 == 0
A, b = (c * w[:, None])[~hold], np.ones((~hold).sum())
scale = np.linalg.norm(A, axis=0); scale[scale == 0] = 1
A = A / scale
# non-negative least squares by coordinate descent (a little ridge, as some counts go together)
G, h = A.T @ A + 1e-7 * len(b) * np.eye(A.shape[1]), A.T @ b
x = np.zeros(A.shape[1])
for it in range(200000):
	old = x.copy()
	for j in range(len(x)):
		x[j] = max(0, x[j] + (h[j] - G[j] @ x) / G[j, j])
	if abs(x - old).max() < 1e-9:
		break
x = x / scale
for n, v in zip(names, x):
	print('%s %.2f' % (n, v * 1000))
e = (c @ x / t - 1)[hold] * 100
sys.stderr.write('%d searches, kept back %d: mean error %.2f%%, rms %.2f%%, worst %.1f%%\n' % (len(t), hold.sum(), e.mean(), (e ** 2).mean() ** .5, abs(e).max()))
