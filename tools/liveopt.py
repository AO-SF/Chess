#!/usr/bin/env python3
# Rewrites the engine's assembly, in place, to use the newer VM instructions where a register's value turns out
# not to be needed afterwards:
#
# compare-and-skip (ArduinoOS e7bcf34):
#   cmp  rX rA B  / skipCC rX  ->  skipCC  rA B     (cmp: unsigned; CC: eq neq lt le gt ge)
#   cmps rX rA B  / skipCC rX  ->  skipCCs rA B     (lt le gt ge become lts les gts ges; eq neq stay)
#   cmp  rX rA rA / skipeqz rX ->  skipeq rA 0      (and skipneqz -> skipneq rA 0)
#   B is a register or a constant 0-255 (0-254 for gts/les).
# ALU immediate and absolute load/store (ArduinoOS c1ae016; tools/peephole.py does these too, but only for r5
# or the destination register, as it looks no further than the next label):
#   mov rT C   / op rD rA rT    ->  op rD rA C        (C 0-255)
#   mov rT var / load8 rD rT    ->  load8 rD var      (also load16; var: an ab/aw variable)
#   mov rT var / store8 rT rV   ->  store8 var rV     (also store16)
# 8 bit loads with an offset (ArduinoOS 2a01881; offsets -64..63):
#   mov rX rY / incN rX / load8 rD rX  ->  load8 rD rY N        (decN: -N; rX not needed afterwards, or rX is rD)
#   incN rX / load8 rD rX              ->  load8step rD rX N    (rX += N, then rD = [rX]: always the same)
#
# "Not needed" comes from a liveness analysis over all of the engine's files (both front ends), following jumps, skips and
# fall-through. Calls and returns are interprocedural: a call reads what the callee reads before writing it,
# and the registers live at a ret are those live after any call to a function that can reach it. Calls to
# library functions read their arguments (LIBRARY_ARGS). An indirect jump (other than a return) reads what any label used as a value
# reads, and anything else the analysis can't follow (returns of functions reached through labels used as
# values, library code, the end of a file) counts as reading every register. A pair is left alone
# if its first instruction is the target of a skip (the skip would then cover a different instruction).
#
# The new skips cover exactly one machine instruction, so the instruction after one must be one: the
# assembler rejects anything else (e.g. a call to a label over 8 KB away, push8/pop8). This script assembles
# the result and undoes the conversions the assembler complains about.
#
# usage: python3 tools/liveopt.py   (set AOS to the ArduinoOS checkout if it isn't at the default location;
#        idempotent; run it again after regenerating gen.s, struct.s or tables.s)
import glob, os, re, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
aos = os.environ.get('AOS', '/home/dan/Documents/Programming/ArduinoOS')
REGS = ['r%d' % i for i in range(8)]
ALL = frozenset(REGS[:6])
ARGS = frozenset(REGS[:5])
DATA = {'db', 'dw', 'ab', 'aw', 'const', 'require', 'requireend'}
ALU3 = {'add', 'sub', 'mul', 'div', 'xor', 'or', 'and', 'cmp', 'cmps', 'shl', 'shr'}
UNSIGNED = {'eq': 'eq', 'neq': 'neq', 'lt': 'lt', 'le': 'le', 'gt': 'gt', 'ge': 'ge'}
SIGNED = {'eq': 'eq', 'neq': 'neq', 'lt': 'lts', 'le': 'les', 'gt': 'gts', 'ge': 'ges'}
SKIP_PROGRAMS = {'bench.s'}
PROGRAMS = ['chess.s', 'play.s']  # the front ends: their files are analysed as one program, a label defined
# in several of them (the search's report hooks) reaching every definition, so a change suits them all
# the library functions the engine calls, and the registers they take (from their comments in ArduinoOS's
# src/userspace/bin/lib); any other library call reads r0-r4
LIBRARY_ARGS = {'exit': {'r0'}, 'puts0': {'r0'}, 'putc0': {'r0'}, 'putdec': {'r0'}, 'putdecsigned': {'r0'},
	'int32put0': {'r0'}, 'strtoint': {'r0'}, 'int32add16': {'r0', 'r1'}, 'int32mul16': {'r0', 'r1'},
	'int32div16': {'r0', 'r1'}}  # a separate program (the VM timing benchmark): its instruction mix must not change

def toks(line):
	return line.split(';')[0].split()

def isreg(x):
	return x in REGS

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

def effect(t):
	# (registers read, registers certainly written) by one line
	op, a = t[0], t[1:]
	regs = {x for x in a if isreg(x)}
	if op == 'mov':
		return ({a[1]} if isreg(a[1]) else set()), {a[0]}
	if op in ALU3 and len(a) == 3:
		return {x for x in a[1:] if isreg(x)}, {a[0]}
	if op == 'not' and len(a) == 2:
		return {x for x in a[1:] if isreg(x)}, {a[0]}
	if op in ('load8', 'load16'):
		return ({a[1]} if isreg(a[1]) else set()), {a[0]}
	if op == 'load8step':
		return {a[1]}, {a[0], a[1]} if a[0] == a[1] else {a[0]}
	if op in ('store8', 'store16', 'push16', 'push8'):
		return regs, set()
	if op in ('pop16', 'pop8'):
		return set(), {a[0]}
	if re.fullmatch(r'(inc|dec)\d*', op):
		return {a[0]}, {a[0]}
	if op == 'call':
		return set(LIBRARY_ARGS.get(a[0], ARGS)) | regs, set()
	if op == 'syscall':
		return set(ARGS), set()
	# skips, xchg8, clz, anything else: read every register named, write none (conservative)
	return regs, set()

def liveness(lines):
	# lines: list of (file index, text). Returns (live_out per line, T: tokens per line).
	n = len(lines)
	T = [toks(l) for _, l in lines]
	labels = {}
	for i, t in enumerate(T):
		if t and t[0] == 'label':
			labels.setdefault(t[1], []).append(i)  # (a front end's hooks are defined once in each front end)
	valueLabels = set()
	for t in T:
		if not t or t[0] in ('label', 'jmp', 'call'):
			continue
		for x in t[1:]:
			for y in x.split(','):
				if y in labels:
					valueLabels.add(y)
	def nextCode(i):
		j = i + 1
		while j < n and lines[j][0] == lines[i][0]:
			if T[j]:
				return None if T[j][0] in DATA else j
			j += 1
		return None  # end of file: unknown
	succ = []
	for i, t in enumerate(T):
		if not t or t[0] in DATA:
			succ.append(None)
			continue
		op = t[0]
		nx = nextCode(i)
		if op == 'jmp':
			s = list(labels[t[1]]) if t[1] in labels else ['ALL']
		elif op == 'ret' or (op == 'mov' and t[1:] == ['r7', 'r5']):
			# (the engine's 'mov r7 r5' jumps are all returns: functions that pop their return address to
			# reach the stack under it)
			s = ['RET']
		elif op == 'mov' and t[1] == 'r7':
			s = ['INDIRECT']
		elif op == 'call' and t[1] == 'exit':
			s = []  # doesn't return
		elif op.startswith('skip'):
			nn = nextCode(nx) if nx is not None else None
			s = [nx if nx is not None else 'ALL', nn if nn is not None else 'ALL']
		else:
			s = [nx if nx is not None else 'ALL']
		succ.append(s)
	def retsFrom(start):
		seen, stack, rets = set(), [start], set()
		while stack:
			i = stack.pop()
			if i in seen or succ[i] is None:
				continue
			seen.add(i)
			for s in succ[i]:
				if s == 'RET':
					rets.add(i)
				elif s not in ('ALL', 'INDIRECT'):
					stack.append(s)
		return rets
	callSites = {}  # ret line -> the calls whose callee can reach it
	allRets = set()
	for i, t in enumerate(T):
		if t and t[0] == 'call' and t[1] in labels and t[1] not in valueLabels:
			for d in labels[t[1]]:
				for r in retsFrom(d):
					callSites.setdefault(r, set()).add(i)
	for l in valueLabels:
		for d in labels[l]:
			allRets |= retsFrom(d)
	eff = [effect(t) if t and t[0] not in DATA else (set(), set()) for t in T]
	def solve(summary, use):
		# summary: returns read nothing, giving at each function's entry the registers it reads before writing
		# them (its own use, whatever its callers do afterwards). Otherwise a ret reads what's live after the
		# calls that can reach it, and a call reads its callee's use from the summary pass plus what's live after.
		liveIn = [frozenset() for _ in range(n)]
		liveOut = [frozenset() for _ in range(n)]
		changed = True
		while changed:
			changed = False
			for i in range(n - 1, -1, -1):
				if succ[i] is None:
					continue
				out = set()
				for s in succ[i]:
					if s == 'ALL':
						out |= ALL
					elif s == 'INDIRECT':
						# an indirect jump can only reach a label used as a value (e.g. commandTable's handlers)
						for l in valueLabels:
							for d in labels[l]:
								out |= liveIn[d]
					elif s == 'RET':
						if summary:
							pass
						elif i in allRets or i not in callSites:
							out |= ALL
						else:
							for c in callSites[i]:
								out |= liveOut[c]
					else:
						out |= liveIn[s]
				r, w = eff[i]
				t = T[i]
				if t[0] == 'call' and len(t) == 2 and t[1] in labels:
					r = set()
					for d in labels[t[1]]:
						r |= (liveIn if summary else use)[d]
				inn = frozenset(r | (out - w))
				if inn != liveIn[i] or out != liveOut[i]:
					liveIn[i], liveOut[i] = inn, frozenset(out)
					changed = True
		return liveIn, liveOut
	use, _ = solve(True, None)
	liveIn, liveOut = solve(False, use)
	return liveOut, T

def prevSkipped(lines, T, i):
	k = i - 1
	while k >= 0 and lines[k][0] == lines[i][0] and not T[k]:
		k -= 1
	return k >= 0 and lines[k][0] == lines[i][0] and T[k][0].startswith('skip')

def nextLine(lines, T, i):
	# the next line, if it is code in the same file (no blank or comment lines between)
	j = i + 1
	if j < len(lines) and lines[j][0] == lines[i][0] and T[j]:
		return j
	return None

def findCmpSkip(lines, T, live, consts):
	found = []
	for i, t in enumerate(T):
		if not t or t[0] not in ('cmp', 'cmps') or len(t) != 4 or not isreg(t[2]):
			continue
		j = nextLine(lines, T, i)
		if j is None:
			continue
		u = T[j]
		m = re.fullmatch(r'skip(eq|neq|lt|le|gt|ge|eqz|neqz)', u[0])
		if not m or len(u) != 2 or u[1] != t[1] or t[1] in live[j] or prevSkipped(lines, T, i):
			continue
		cc, a, b = m.group(1), t[2], t[3]
		if cc in ('eqz', 'neqz'):
			if a != b:
				continue
			new = 'skip%s %s 0' % (cc[:-1], a)
		else:
			name = (SIGNED if t[0] == 'cmps' else UNSIGNED)[cc]
			if not isreg(b):
				v = value(b, consts)
				if v is None or v < 0 or v > (254 if name in ('gts', 'les') else 255):
					continue
			new = 'skip%s %s %s' % (name, a, b)
		found.append((i, j, new))
	return found

def findMovFold(lines, T, live, consts, ramvars):
	found = []
	for i, t in enumerate(T):
		if not t or t[0] != 'mov' or len(t) != 3 or not isreg(t[1]) or isreg(t[2]) or t[1] in ('r6', 'r7'):
			continue
		j = nextLine(lines, T, i)
		if j is None or prevSkipped(lines, T, i):
			continue
		rT, src, u = t[1], t[2], T[j]
		dead = rT not in live[j]
		op = u[0]
		new = None
		if op in ALU3 and len(u) == 4 and u[3] == rT and u[2] != rT:
			v = value(src, consts)
			if v is not None and 0 <= v <= 255 and (u[1] == rT or dead):
				new = '%s %s %s %s' % (op, u[1], u[2], src)
		elif op in ('load8', 'load16') and len(u) == 3 and u[2] == rT and src in ramvars:
			if u[1] == rT or dead:
				new = '%s %s %s' % (op, u[1], src)
		elif op in ('store8', 'store16') and len(u) == 3 and u[1] == rT and u[2] != rT and src in ramvars:
			if dead:
				new = '%s %s %s' % (op, src, u[2])
		if new:
			found.append((i, j, new))
	return found

def stepOf(t):
	# incN/decN rX -> (rX, signed step), else None
	m = re.fullmatch(r'(inc|dec)(\d*)', t[0]) if t else None
	if not m or len(t) != 2 or not isreg(t[1]):
		return None
	n = int(m.group(2) or 1)
	return t[1], (n if m.group(1) == 'inc' else -n)

def findOffsetLoad(lines, T, live):
	found = []
	for i, t in enumerate(T):
		if not t or t[0] != 'mov' or len(t) != 3 or not isreg(t[1]) or not isreg(t[2]) or 'r7' in t[1:]:
			continue
		j = nextLine(lines, T, i)
		k = nextLine(lines, T, j) if j is not None else None
		if k is None or prevSkipped(lines, T, i):
			continue
		rX, rY = t[1], t[2]
		st, u = stepOf(T[j]), T[k]
		if not st or st[0] != rX or rX == rY or not -64 <= st[1] <= 63:
			continue
		if u[0] != 'load8' or len(u) != 3 or u[2] != rX:
			continue
		if u[1] != rX and rX in live[k]:
			continue
		found.append((i, [j, k], 'load8 %s %s %d' % (u[1], rY, st[1])))
	return found

def findStepLoad(lines, T):
	found = []
	for i, t in enumerate(T):
		st = stepOf(t)
		if not st or not -64 <= st[1] <= 63 or st[0] == 'r7':
			continue
		j = nextLine(lines, T, i)
		if j is None or prevSkipped(lines, T, i):
			continue
		u = T[j]
		if u[0] != 'load8' or len(u) != 3 or u[2] != st[0]:
			continue
		found.append((i, [j], 'load8step %s %s %d' % (u[1], st[0], st[1])))
	return found

def apply(texts, lines, offsets, found):
	out = [list(ls) for ls in texts]
	drop = {}
	used = set()
	count = 0
	for i, js, new in found:
		js = js if isinstance(js, list) else [js]
		if i in used or used & set(js):
			continue
		used |= {i, *js}
		count += 1
		fi = lines[i][0]
		li = i - offsets[fi]
		comments = [c.split(';', 1)[1].rstrip('\n') for c in [out[fi][j - offsets[fi]] for j in reversed(js)] + [out[fi][li]]
			if ';' in c]
		comment = (' ;' + comments[0]) if comments else ''
		out[fi][li] = new + comment + '\n'
		for j in js:
			drop.setdefault(fi, set()).add(j - offsets[fi])
	for fi, ds in drop.items():
		out[fi] = [l for k, l in enumerate(out[fi]) if k not in ds]
	return out, count

def assemble():
	# every program built from these files (the front ends), at the same time (each takes several seconds)
	with tempfile.TemporaryDirectory() as tmp:
		jobs = [subprocess.Popen([os.path.join(aos, 'bin/aosf-asm'), '-I' + os.path.join(aos, 'src/userspace/bin'),
			os.path.join(here, prog), os.path.join(tmp, prog[:-2])], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
			for prog in PROGRAMS if os.path.exists(os.path.join(here, prog))]
		code, msg = 0, ''
		with ThreadPoolExecutor() as pool:
			for job, out in zip(jobs, pool.map(lambda j: j.communicate()[0], jobs)):
				code |= job.returncode
				# (without the warnings: they name a line too, but reject nothing)
				msg += ''.join(l + '\n' for l in out.decode().splitlines() if not l.startswith('warning'))
	return code, msg

def main():
	files = sorted(f for f in glob.glob(os.path.join(here, '*.s')) if os.path.basename(f) not in SKIP_PROGRAMS)
	texts = [open(f).readlines() for f in files]
	original = [list(ls) for ls in texts]
	consts, ramvars = {}, set()
	for ls in texts:
		for l in ls:
			t = toks(l)
			if len(t) >= 3 and t[0] == 'const':
				consts[t[1]] = t[2]
			elif len(t) >= 2 and t[0] in ('ab', 'aw'):
				ramvars.add(t[1])
	exclude = set()  # (file index, new instruction text, line text before) of conversions the assembler rejected
	totals = {'cmp/skip': 0, 'mov fold': 0, 'offset load': 0, 'step load': 0}
	for rnd in range(50):
		lines = [(fi, l) for fi, ls in enumerate(texts) for l in ls]
		offsets, start = [], 0
		for ls in texts:
			offsets.append(start)
			start += len(ls)
		live, T = liveness(lines)
		last = lambda f: f[1][-1] if isinstance(f[1], list) else f[1]
		ok = lambda found: [f for f in found
			if (lines[f[0]][0], f[2], lines[last(f) + 1][1] if last(f) + 1 < len(lines) else '') not in exclude]
		kind = 'cmp/skip'
		found = ok(findCmpSkip(lines, T, live, consts))
		if not found:
			kind = 'mov fold'
			found = ok(findMovFold(lines, T, live, consts, ramvars))
		if not found:
			kind = 'offset load'
			found = ok(findOffsetLoad(lines, T, live))
		if not found:
			kind = 'step load'
			found = ok(findStepLoad(lines, T))
		if not found:
			break
		out, n = apply(texts, lines, offsets, found)
		if kind == 'cmp/skip':
			# check with the assembler (only these can be rejected)
			for f, ls in zip(files, out):
				open(f, 'w').writelines(ls)
			code, msg = assemble()
			bad = [(files.index(m.group(1)), int(m.group(2))) for m in re.finditer(r'(/[^\s:\'"]+\.s):(\d+)', msg)
				if m.group(1) in files]
			if code != 0 or bad:
				for f, ls in zip(files, texts):
					open(f, 'w').writelines(ls)
				if not bad:
					for f, ls in zip(files, original):
						open(f, 'w').writelines(ls)
					sys.exit('assembler failed:\n' + msg)
				for fi, ln in bad:
					k = ln - 1
					for kk in (k, k - 1):
						if 0 <= kk < len(out[fi]) and toks(out[fi][kk])[:1] and toks(out[fi][kk])[0].startswith('skip'):
							after = out[fi][kk + 1] if kk + 1 < len(out[fi]) else ''
							exclude.add((fi, ' '.join(toks(out[fi][kk])), after))
							break
				continue
		texts = out
		totals[kind] += n
	for f, ls, orig in zip(files, texts, original):
		if ls != orig:
			open(f, 'w').writelines(ls)
	code, msg = assemble()
	if code != 0:
		sys.exit('assembler failed at the end:\n' + msg)
	print('compare-and-skip: %d, mov folded: %d, offset loads: %d, step loads: %d' % (totals['cmp/skip'],
		totals['mov fold'], totals['offset load'], totals['step load']), file=sys.stderr)

main()
