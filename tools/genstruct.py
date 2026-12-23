#!/usr/bin/env python3
# Generates struct.s: the pawn and king structure part of the evaluation, as straight-line code.
#
# The terms (each counted for white minus the same for black, as tools/tune/features.py defines them, with
# weights from tools/evalweights.json 'extras'; 0 if absent):
#   passedN    pawns on relative rank N with no enemy pawn ahead on their own or an adjacent file
#   doubled    pawns beyond the first on each file
#   isolated   pawns with no friendly pawn on an adjacent file
#   connected  pawns defended by a friendly pawn
#   kingopen   files next to and including the king's with no friendly pawn
#   shield     friendly pawns 1 and 2 ranks in front of the king on those files
#
#   rookopen   rooks on files with no pawns, and rooksemi: with enemy pawns only (files.s; here only the values)
#   bishoppair two or more bishops (likewise)
#
# The structure terms only change when a pawn or king moves (or a pawn is captured or promoted), so make.s calls
# structUpdate only then. It works from pawnMasks (pm0-pm15: a byte per colour and rank, bit = file, kept by
# make.s) and the kings' squares, and keeps the result in structMg/structEg (saved with the rest of the
# state), adding the change to scoreMg/scoreEg.
#
# usage: python3 tools/genstruct.py > struct.s
import json, os

here = os.path.dirname(os.path.abspath(__file__))
weights = {}
path = os.path.join(here, 'evalweights.json')
if os.path.exists(path):
	weights = json.load(open(path)).get('extras', {})
def wt(name):
	return weights.get(name, [0, 0])

out = []
def w(s):
	out.append(s)

def u16(v):
	return v & 0xFFFF

def pop(reg):
	# reg = popcount(reg), reg in 0-255
	w('mov r5 popTable')
	w('add %s %s r5' % (reg, reg))
	w('load8 %s %s' % (reg, reg))

def lookup(reg, table):
	w('mov r5 %s' % table)
	w('add %s %s r5' % (reg, reg))
	w('load8 %s %s' % (reg, reg))

def accumulate(cnt, name, sign):
	# r3 += sign*cnt*mg, r4 += sign*cnt*eg (cnt is clobbered only if both weights are used)
	mg, eg = wt(name)
	for acc, v in (('r3', mg), ('r4', eg)):
		op = 'add' if sign > 0 else 'sub'
		if v == 0:
			continue
		if v < 0:
			v = -v
			op = 'sub' if op == 'add' else 'add'
		if v == 1:
			w('%s %s %s %s' % (op, acc, acc, cnt))
		elif v <= 255:
			w('mul r5 %s %d' % (cnt, v))
			w('%s %s %s r5' % (op, acc, acc))
		else:
			w('mov r5 %d' % u16(v))
			w('mul r5 %s r5' % cnt)
			w('%s %s %s r5' % (op, acc, acc))

def label(name):
	w('label ' + name)

def side(white):
	c = 'W' if white else 'B'
	own = 0 if white else 8
	enemy = 8 if white else 0
	sign = 1 if white else -1
	rel = (lambda r: r) if white else (lambda r: 7 - r)
	ranks = range(1, 7)
	w('; ---- %s ----' % ('white' if white else 'black'))
	# F (files with pawns) in r2, and the pawn count in r1 for doubled pawns (only if some term needs them)
	needF = True  # (files.s)
	needCount = wt('doubled') != [0, 0]
	if not needCount:  # (two ranks at a time)
		w('load16 r2 pm%d' % (own + 1))
		for r in (3, 5):
			w('load16 r0 pm%d' % (own + r))
			w('or r2 r2 r0')
		w('shr r0 r2 8')
		w('or r2 r2 r0')
		w('and r2 r2 255')
	elif needF:
		if needCount:
			w('mov r1 0')
		for r in ranks:
			if r == ranks[0] and not needCount:
				w('load8 r2 pm%d' % (own + r))
				continue
			w('load8 r0 pm%d' % (own + r))
			w('or r2 r2 r0' if r != ranks[0] else 'mov r2 r0')
			if needCount:
				pop('r0')
				w('add r1 r1 r0')
	w('store8 newFiles%s r2' % c)
	# doubled = pawns - files
	if wt('doubled') != [0, 0]:
		w('mov r0 r2')
		pop('r0')
		w('sub r1 r1 r0')
		accumulate('r1', 'doubled', sign)
	# king: file span in r1, then kingopen = popcount(span & ~F), shield = own pawns 1-2 ranks ahead in span
	if wt('kingopen') != [0, 0] or wt('shield') != [0, 0]:
		kingSq = 'wList' if white else 'bList'
		w('load8 r0 %s ; king square' % kingSq)
		w('and r1 r0 7')
		lookup('r1', 'kingSpanTable')
		if wt('kingopen') != [0, 0]:
			w('xor r0 r2 255')
			w('and r0 r0 r1')
			pop('r0')
			accumulate('r0', 'kingopen', sign)
			if wt('shield') != [0, 0]:
				w('load8 r0 %s ; king square again' % kingSq)
		if wt('shield') != [0, 0]:
			# king's rank index r0>>4 (0x88: at most 7); pawn masks ahead: own+kr+1 and +2 (white), -1 and -2
			# (black). The pointer goes in r2 if F isn't needed afterwards (by isolated), else on the stack.
			w('shr r0 r0 4')
			w('cmp r5 r0 %d' % (7 if white else 0))
			w('skipneq r5')
			w('jmp struct%sShieldDone' % c)
			step = 'inc' if white else 'dec'
			keepF = wt('isolated') != [0, 0]
			ptr = 'r0' if keepF else 'r2'
			w('mov r5 pm%d' % own)
			w('add %s r0 r5' % ptr)
			w('%s %s ; the mask 1 rank ahead of the king' % (step, ptr))
			if keepF:
				w('push16 r0')
				w('load8 r0 r0')
			else:
				w('load8 r0 r2')
			w('and r0 r0 r1')
			pop('r0')
			if keepF:
				w('pop16 r5')
				w('push16 r0')
				w('%s r5 ; 2 ranks ahead (for a king on the 7th relative rank this is the other' % step)
				w('; colour\'s back rank byte, always 0)')
				w('load8 r0 r5')
				w('and r0 r0 r1')
				pop('r0')
				w('pop16 r5')
				w('add r0 r0 r5')
			else:
				w('%s r2 ; 2 ranks ahead (for a king on the 7th relative rank this is the other' % step)
				w('; colour\'s back rank byte, always 0)')
				w('load8 r2 r2')
				w('and r2 r2 r1')
				pop('r2')
				w('add r0 r0 r2')
			accumulate('r0', 'shield', sign)
			label('struct%sShieldDone' % c)
	# isolated: pawns on files in F & ~adjacent(F)
	if wt('isolated') != [0, 0]:
		w('mov r0 r2')
		lookup('r0', 'adjTable')
		w('mov r5 255')
		w('xor r0 r0 r5')
		w('and r2 r2 r0 ; isolated files')
		w('cmp r0 r2 r2')
		w('skipneqz r0')
		w('jmp struct%sIsoDone' % c)
		w('mov r1 0')
		for r in ranks:
			w('mov r0 pm%d' % (own + r))
			w('load8 r0 r0')
			w('and r0 r0 r2')
			pop('r0')
			w('add r1 r1 r0')
		accumulate('r1', 'isolated', sign)
		label('struct%sIsoDone' % c)
	# connected: own[r] & adjacent(own[r-1]) (white), own[r] & adjacent(own[r+1]) (black)
	if wt('connected') != [0, 0]:
		w('mov r1 0')
		order = list(ranks) if white else list(reversed(ranks))
		for r in order:
			behind = r - 1 if white else r + 1
			if not 1 <= behind <= 6:
				continue
			w('mov r0 pm%d' % (own + behind))
			w('load8 r0 r0')
			lookup('r0', 'adjTable')
			w('mov r5 pm%d' % (own + r))
			w('load8 r5 r5')
			w('and r0 r0 r5')
			pop('r0')
			w('add r1 r1 r0')
		accumulate('r1', 'connected', sign)
	# passed: from the most advanced rank back, r2 = enemy pawns on the ranks ahead
	# (r2 is empty until the first enemy rank is added). Each rank: skip it if it has no own pawns, then keep
	# those on free files.
	if any(wt('passed%d' % (rel(r) + 1)) != [0, 0] for r in ranks):
		r2empty = True
		order = list(reversed(ranks)) if white else list(ranks)
		for r in order:
			ahead = r + 1 if white else r - 1
			if 1 <= ahead <= 6:
				if r2empty:
					w('load8 r2 pm%d' % (enemy + ahead))
					r2empty = False
				else:
					w('load8 r0 pm%d' % (enemy + ahead))
					w('or r2 r2 r0')
			name = 'passed%d' % (rel(r) + 1)
			if wt(name) == [0, 0]:
				continue
			w('load8 r0 pm%d' % (own + r))
			w('cmp r5 r0 r0')
			w('skipneqz r5')
			w('jmp struct%sPassed%d' % (c, r))
			if not r2empty:
				w('mov r5 freeTable')
				w('add r5 r5 r2')
				w('load8 r5 r5')
				w('and r0 r0 r5')
				w('cmp r5 r0 r0')
				w('skipneqz r5')
				w('jmp struct%sPassed%d' % (c, r))
			pop('r0')
			accumulate('r0', name, sign)
			label('struct%sPassed%d' % (c, r))

w('; struct.s - generated by tools/genstruct.py: the pawn and king structure part of the evaluation (see there)')
w('')
w('; pawnMasks: pm0-pm7 white, pm8-pm15 black, by rank index (0 = rank 1); bit n = file n (a=0)')
for i in range(16):
	w('ab pm%d 1' % i)
w('')
w('; structUpdate() - recomputes the structure score (white\'s point of view) and adds its change to')
w('; scoreMg/scoreEg. Uses r0-r5.')
label('structUpdate')
w('mov r3 0')
w('mov r4 0')
side(True)
side(False)
w('; scoreMg += r3-structMg, structMg = r3 (and the same for eg)')
for acc, part in (('r3', 'Mg'), ('r4', 'Eg')):
	w('load16 r1 struct%s' % part)
	w('store16 struct%s %s' % (part, acc))
	w('sub %s %s r1' % (acc, acc))
	w('load16 r1 score%s' % part)
	w('add r1 r1 %s' % acc)
	w('store16 score%s r1' % part)
w('; if the files with pawns have changed, the rooks on them need correcting (files.s)')
w('load16 r1 filesW')
w('load16 r2 newFilesW')
w('skipeq r1 r2')
w('jmp rookFilesChanged')
w('ret')
w('')

# A king move without a pawn capture: only the king's own terms change. structKingW/B(r0=0x88 square) returns r0=files next to
# and including the king's without a friendly pawn, r1=pawns in its shield; the change is the to square's less the from
# square's.
assert wt('isolated') == [0, 0]
w("; structKingMoved() - structUpdate for a king move which didn't take a pawn: only that king's own terms change. Uses r0-r5.")
w('label structKingMoved')
def accumulateChange(name, sign):
	# structMg/structEg and the score += sign*r0*weight (r0 can be negative: the product's low 16 bits are right)
	for v, part in zip(wt(name), ('Mg', 'Eg')):
		if v:
			w('mov r5 %d' % u16(v * sign))
			w('mul r5 r0 r5')
			w('add %s %s r5' % (('r3', 'r3') if part == 'Mg' else ('r4', 'r4')))
w('load8 r0 mkPiece')
w('skip5 r0')
w('jmp structKingMovedB')
for c, sign in (('W', 1), ('B', -1)):
	if c == 'B':
		w('label structKingMovedB')
	w('load16 r0 mkMove')
	w('shr r0 r0 8')
	w('and r0 r0 119')
	w('call structKing%s' % c)
	w('push16 r0')
	w('push16 r1')
	w('load16 r0 mkMove')
	w('and r0 r0 119')
	w('call structKing%s' % c)
	w('pop16 r2')
	w('sub r1 r1 r2')
	w('pop16 r2')
	w('sub r0 r0 r2')
	w('mov r3 0')
	w('mov r4 0')
	accumulateChange('kingopen', sign)
	w('mov r0 r1')
	accumulateChange('shield', sign)
	if c == 'W':
		w('jmp structKingScore')
w('label structKingScore')
for acc, part in (('r3', 'Mg'), ('r4', 'Eg')):
	for v in ('struct', 'score'):
		w('load16 r0 %s%s' % (v, part))
		w('add r0 r0 %s' % acc)
		w('store16 %s%s r0' % (v, part))
w('ret')
for c, own, last, step in (('W', 0, 7, 1), ('B', 8, 0, -1)):
	w('label structKing%s' % c)
	w('and r2 r0 7')
	lookup('r2', 'kingSpanTable')
	w('shr r3 r0 4')
	w('load8 r0 files%s' % c)
	w('xor r0 r0 255')
	w('and r0 r0 r2')
	pop('r0')
	w('mov r1 0')
	w('skipneq r3 %d' % last)
	w('ret')
	w('mov r5 pm%d' % own)
	w('add r3 r3 r5')
	w('load8 r1 r3 %d' % step)
	w('and r1 r1 r2')
	pop('r1')
	w('load8 r3 r3 %d ; (2 ranks ahead: see structUpdate)' % (2 * step))
	w('and r3 r3 r2')
	pop('r3')
	w('add r1 r1 r3')
	w('ret')
w('')

def table(name, f):
	w('db %s %s' % (name, ','.join(str(f(x)) for x in range(256))))

w('; popTable[x]: bits set in x. adjTable[x]: files next to those in x. freeTable[x]: files neither in x nor')
w('; next to them. kingSpanTable[f]: files f-1..f+1.')
table('popTable', lambda x: bin(x).count('1'))
table('adjTable', lambda x: ((x << 1) | (x >> 1)) & 255)
table('freeTable', lambda x: (~(x | (x << 1) | (x >> 1))) & 255)
for n in ('rooksemi', 'rookopen'):
	w('dw %s %d,%d' % (('rookFileSemi' if n == 'rooksemi' else 'rookFileOpen',) + tuple(u16(v) for v in wt(n))))
w('const PairMg %d' % u16(wt('bishoppair')[0]))
w('const PairEg %d' % u16(wt('bishoppair')[1]))
w('db kingSpanTable %s' % ','.join(str((7 << f >> 1) & 255) for f in range(8)))
print('\n'.join(out))
