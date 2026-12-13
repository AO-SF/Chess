#!/usr/bin/env python3
# Rewrites the engine's assembly to use the ALU immediate and absolute load/store instructions (ArduinoOS
# c1ae016), removing the 'mov' into a scratch register that they replace:
#   mov rT C   / op rD rA rT    ->  op rD rA C        (op: add sub mul div xor or and cmp cmps shl shr; C 0-255)
#   mov rT var / load8 rD rT    ->  load8 rD var      (also load16; var: an ab/aw variable)
#   mov rT var / store8 rT rV   ->  store8 var rV     (also store16)
# only when rT's value isn't needed afterwards: rT is the destination (rD), or rT is r5 and is written before
# it is read again (looking forward to the next label, jump, call or return). The mov must not directly follow
# a skip (the skip would then cover the new instruction instead), and nothing may come between the pair.
#
# usage: python3 tools/peephole.py FILE.s ...   (rewrites the files; symbols are read from every .s file in
#        the engine's directory), or with '-' as a filter, e.g. python3 tools/gengen.py | python3 tools/peephole.py - > gen.s
import glob, os, re, sys

here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ALU = {'add', 'sub', 'mul', 'div', 'xor', 'or', 'and', 'cmp', 'cmps', 'shl', 'shr'}
REGS = {'r%d' % i for i in range(8)}

def symbols(extra=()):
	# consts and RAM variables from every .s file, plus 'extra' lines (a filter's input: its file may be the one
	# being written, already emptied by the shell's redirection)
	consts, ramvars = {}, set()
	lines = list(extra)
	for path in glob.glob(os.path.join(here, '*.s')):
		lines += open(path).readlines()
	for line in lines:
		t = line.split(';')[0].split()
		if len(t) >= 3 and t[0] == 'const':
			consts[t[1]] = t[2]
		elif len(t) >= 2 and t[0] in ('ab', 'aw'):
			ramvars.add(t[1])
	return consts, ramvars

def value(tok, consts, depth=0):
	if depth > 10:
		return None
	if re.fullmatch(r'-?\d+', tok):
		return int(tok)
	if re.fullmatch(r'0x[0-9a-fA-F]+', tok):
		return int(tok, 16)
	if re.fullmatch(r"'.'", tok):
		return ord(tok[1])
	if tok in consts:
		return value(consts[tok], consts, depth + 1)
	return None

def toks(line):
	return line.split(';')[0].split()

def reads_writes(t):
	# registers an instruction reads and writes (approximate, conservative for reads)
	op = t[0]
	regs = [x for x in t[1:] if x in REGS]
	if op == 'mov':
		return set(t[2:3]) & REGS, {t[1]}
	if op in ALU:
		if op in ('cmp', 'cmps'):
			return set(t[2:4]) & REGS, {t[1]}
		return set(t[2:4]) & REGS, {t[1]}
	if op in ('load8', 'load16'):
		return set(t[2:3]) & REGS, {t[1]}
	if op in ('store8', 'store16'):
		return set(t[1:3]) & REGS, set()
	if op == 'pop16' or op == 'pop8':
		return set(), {t[1]}
	if op == 'not':
		return set(t[2:3]) & REGS, {t[1]}
	if re.fullmatch(r'(inc|dec)\d*', op):
		return {t[1]}, {t[1]}
	# push, skip, xchg8, clz, others: treat every register named as read (and written, harmlessly)
	return set(regs), set()

def dead_after(lines, i, reg):
	# is reg's value unused after line i? (only reasoned about for r5)
	j = i + 1
	prev_skip = False
	while j < len(lines):
		t = toks(lines[j])
		j += 1
		if not t:
			continue
		op = t[0]
		if op in ('label',):
			return False
		if op in ('call',):
			return reg == 'r5' and not (len(t) > 1 and t[1] == 'r5')
		if op in ('ret', 'jmp', 'syscall'):
			return False
		if op in ('db', 'dw', 'ab', 'aw', 'const', 'require', 'requireend'):
			return False
		r, w = reads_writes(t)
		if reg in r:
			return False
		if reg in w and not prev_skip:
			return True
		prev_skip = op.startswith('skip')
	return False

def optimise(lines, consts, ramvars):
	out = list(lines)
	changed = 0
	i = 0
	while i + 1 < len(out):
		t = toks(out[i])
		u = toks(out[i + 1])
		if len(t) == 3 and t[0] == 'mov' and t[1] in REGS and t[2] not in REGS and u:
			rT, src = t[1], t[2]
			prev = None
			k = i - 1
			while k >= 0 and not toks(out[k]):
				k -= 1
			if k >= 0 and toks(out[k]):
				prev = toks(out[k])[0]
			if prev is not None and prev.startswith('skip'):
				i += 1
				continue
			new = None
			op = u[0]
			comment = out[i + 1][len(out[i + 1].split(';')[0]):] if ';' in out[i + 1] else ''
			if op in ALU and len(u) == 4 and u[3] == rT and u[2] != rT:
				v = value(src, consts)
				if v is not None and 0 <= v <= 255 and (u[1] == rT or (rT == 'r5' and dead_after(out, i + 1, rT))):
					new = '%s %s %s %s' % (op, u[1], u[2], src)
			elif op in ('load8', 'load16') and len(u) == 3 and u[2] == rT and src in ramvars:
				if u[1] == rT or (rT == 'r5' and dead_after(out, i + 1, rT)):
					new = '%s %s %s' % (op, u[1], src)
			elif op in ('store8', 'store16') and len(u) == 3 and u[1] == rT and u[2] != rT and src in ramvars:
				if rT == 'r5' and dead_after(out, i + 1, rT):
					new = '%s %s %s' % (op, src, u[2])
			if new is not None:
				if not comment.strip() and ';' in out[i]:
					comment = ' ' + out[i][out[i].index(';'):].rstrip('\n')
				out[i:i + 2] = [new + comment.rstrip('\n') + ('\n' if out[i + 1].endswith('\n') else '')]
				changed += 1
				continue
		i += 1
	return out, changed

if __name__ == '__main__':
	total = 0
	if sys.argv[1:] == ['-']:
		lines = sys.stdin.readlines()
		consts, ramvars = symbols(lines)
		new, n = optimise(lines, consts, ramvars)
		sys.stdout.writelines(new)
		sys.exit(0)
	consts, ramvars = symbols()
	for path in sys.argv[1:]:
		lines = open(path).readlines()
		new, n = optimise(lines, consts, ramvars)
		if n:
			open(path, 'w').writelines(new)
		print('%s: %d' % (path, n), file=sys.stderr)
		total += n
	print('total: %d' % total, file=sys.stderr)
