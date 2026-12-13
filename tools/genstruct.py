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
# They only change when a pawn or king moves (or a pawn is captured or promoted), so make.s calls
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
	op = 'add' if sign > 0 else 'sub'
	for acc, v in (('r3', mg), ('r4', eg)):
		if v == 0:
			continue
		if v == 1:
			w('%s %s %s %s' % (op, acc, acc, cnt))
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
	needF = any(wt(n) != [0, 0] for n in ('doubled', 'isolated', 'kingopen', 'shield'))
	needCount = wt('doubled') != [0, 0]
	if needF:
		w('mov r2 0')
		if needCount:
			w('mov r1 0')
		for r in ranks:
			w('mov r0 pm%d' % (own + r))
			w('load8 r0 r0')
			w('or r2 r2 r0')
			if needCount:
				pop('r0')
				w('add r1 r1 r0')
	# doubled = pawns - files
	if wt('doubled') != [0, 0]:
		w('mov r0 r2')
		pop('r0')
		w('sub r1 r1 r0')
		accumulate('r1', 'doubled', sign)
	# king: file span in r1, then kingopen = popcount(span & ~F), shield = own pawns 1-2 ranks ahead in span
	if wt('kingopen') != [0, 0] or wt('shield') != [0, 0]:
		w('mov r0 %s' % ('wList' if white else 'bList'))
		w('load8 r0 r0 ; king square')
		w('push16 r0')
		w('mov r5 7')
		w('and r1 r0 r5')
		lookup('r1', 'kingSpanTable')
		if wt('kingopen') != [0, 0]:
			w('mov r0 255')
			w('xor r0 r2 r0')
			w('and r0 r0 r1')
			pop('r0')
			accumulate('r0', 'kingopen', sign)
		w('pop16 r0')
		if wt('shield') != [0, 0]:
			# rank index of the king: r0>>4; pawn masks ahead: own+kr+1, own+kr+2 (white) or own+kr-1, -2
			w('mov r5 4')
			w('shr r0 r0 r5')
			w('mov r5 7')
			w('and r0 r0 r5')
			edge = 7 if white else 0
			w('mov r5 %d' % edge)
			w('cmp r5 r0 r5')
			w('skipneq r5')
			w('jmp struct%sShieldDone' % c)
			step = 'inc r0' if white else 'dec r0'
			w('mov r5 pm%d' % own)
			w('add r0 r0 r5')
			w(step + ' ; the mask 1 rank ahead of the king')
			w('push16 r0')
			w('load8 r0 r0')
			w('and r0 r0 r1')
			pop('r0')
			w('pop16 r5')
			w('push16 r0')
			w(step.replace('r0', 'r5') + ' ; 2 ranks ahead (for a king on the 7th relative rank this is the other')
			w('; colour\'s back rank byte, always 0)')
			w('load8 r0 r5')
			w('and r0 r0 r1')
			pop('r0')
			w('pop16 r5')
			w('add r0 r0 r5')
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
	if any(wt('passed%d' % (rel(r) + 1)) != [0, 0] for r in ranks):
		w('mov r2 0')
		order = list(reversed(ranks)) if white else list(ranks)
		for r in order:
			ahead = r + 1 if white else r - 1
			if 1 <= ahead <= 6:
				w('mov r0 pm%d' % (enemy + ahead))
				w('load8 r0 r0')
				w('or r2 r2 r0')
			name = 'passed%d' % (rel(r) + 1)
			if wt(name) == [0, 0]:
				continue
			w('mov r0 r2')
			lookup('r0', 'freeTable')
			w('mov r5 pm%d' % (own + r))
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
w('mov r0 structMg')
w('load16 r1 r0')
w('store16 r0 r3')
w('sub r3 r3 r1')
w('mov r0 scoreMg')
w('load16 r1 r0')
w('add r1 r1 r3')
w('store16 r0 r1')
w('mov r0 structEg')
w('load16 r1 r0')
w('store16 r0 r4')
w('sub r4 r4 r1')
w('mov r0 scoreEg')
w('load16 r1 r0')
w('add r1 r1 r4')
w('store16 r0 r1')
w('ret')
w('')

def table(name, f):
	w('db %s %s' % (name, ','.join(str(f(x)) for x in range(256))))

w('; popTable[x]: bits set in x. adjTable[x]: files next to those in x. freeTable[x]: files neither in x nor')
w('; next to them. kingSpanTable[f]: files f-1..f+1.')
table('popTable', lambda x: bin(x).count('1'))
table('adjTable', lambda x: ((x << 1) | (x >> 1)) & 255)
table('freeTable', lambda x: (~(x | (x << 1) | (x >> 1))) & 255)
w('db kingSpanTable %s' % ','.join(str((7 << f >> 1) & 255) for f in range(8)))
print('\n'.join(out))
