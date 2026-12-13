#!/usr/bin/env python3
# Profiles the engine in the emulator: runs the given UCI commands and prints where the VM instructions went, by
# function (a label with a '; name(...' comment just above it) and by label.
# Usage: tools/profile.py "command1" "command2" ... [--top N]
#   e.g. tools/profile.py "position startpos" "go depth 4"
import os, re, subprocess, sys, tempfile

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
aos = os.environ.get('AOS', '/home/dan/Documents/Programming/ArduinoOS')
args = sys.argv[1:]
top = 25
if '--top' in args:
	i = args.index('--top')
	top = int(args[i + 1])
	del args[i:i + 2]

tmp = tempfile.mkdtemp()
binPath = os.path.join(tmp, 'chess')
asm = subprocess.run([os.path.join(aos, 'bin/aosf-asm'), '--verbose', '-I' + os.path.join(aos, 'src/userspace/bin'),
	os.path.join(root, 'chess.s'), binPath], stdout=subprocess.PIPE).stdout.decode()
labels = []
for line in asm.splitlines():
	m = re.match(r'\s+\d+ 0x([0-9A-Fa-f]{4}) : label (\S+) \((.*?):(\d+)', line)
	if m:
		labels.append((int(m.group(1), 16), m.group(2), m.group(3), int(m.group(4))))
labels.sort()

# functions: labels preceded in their source by a comment line starting '; <label>('
funcs = set()
srcCache = {}
for addr, name, path, lineNum in labels:
	if path not in srcCache:
		try:
			srcCache[path] = open(path).read().splitlines()
		except OSError:
			srcCache[path] = []
	src = srcCache[path]
	# walk up the comment block above the label (skipping variable/constant lines)
	i = lineNum - 2
	while i >= 0 and (src[i].startswith(';') or src[i].split(' ')[0] in ('aw', 'ab', 'const', 'db', 'dw')):
		if src[i].startswith('; ' + name + '(') or src[i].startswith('; ' + name + ' '):
			funcs.add(name)
		i -= 1

prof = os.path.join(tmp, 'profile')
script = '\n'.join(args) + '\nquit\n'
r = subprocess.run([os.path.join(aos, 'bin/aosf-emu'), '--count', '--profile', prof, binPath], input=script.encode(),
	stdout=subprocess.PIPE, stderr=subprocess.PIPE)
sys.stdout.write(r.stdout.decode())
sys.stderr.write(r.stderr.decode())
counts = {}
for line in open(prof):
	a, n = line.split()
	counts[int(a, 16)] = int(n)
total = sum(counts.values())

byLabel, byFunc = {}, {}
li = 0
curLabel = curFunc = '(start)'
for addr in sorted(counts):
	while li < len(labels) and labels[li][0] <= addr:
		curLabel = labels[li][1]
		if curLabel in funcs:
			curFunc = curLabel
		li += 1
	byLabel[curLabel] = byLabel.get(curLabel, 0) + counts[addr]
	byFunc[curFunc] = byFunc.get(curFunc, 0) + counts[addr]
print('total instructions: %d' % total)
print('by function:')
for name, n in sorted(byFunc.items(), key=lambda x: -x[1])[:top]:
	print('  %10d %5.1f%%  %s' % (n, 100.0 * n / total, name))
print('by label:')
for name, n in sorted(byLabel.items(), key=lambda x: -x[1])[:top]:
	print('  %10d %5.1f%%  %s' % (n, 100.0 * n / total, name))
