#!/usr/bin/env python3
# Generates gen.s (run: python3 tools/gengen.py > gen.s): move generation and attack detection, written out
# separately for each side so that colour tests are single skipN instructions with no runtime colour logic.
#
# Board conventions (see chess.s):
# - Squares are pointers BoardBase+sq (sq = 0x88 index), so stepping is an incN/decN on a register.
# - A board byte: piece type in bits 0-2 (B=1 R=2 Q=3 P=4 N=5 K=6), bit 4 = black piece, bit 5 = white piece,
#   bit 6 = empty. Off-board bytes (the padding, and the 0x88 holes, which hold piece list indices 0-15)
#   have none of bits 4-6 set, so they look neither empty nor capturable.
# - Piece lists: bytes holding squares, ended by 0xFF (bit 7 set). Index 0 is always the king.
# - Moves: (from<<8)|to, plus flag bits in bits 3 and 7 of each byte (see chess.s). For a piece on from,
#   key=(from^0x81)<<8, and key^targetPtr gives the plain move.
# - Generated moves are pushed onto the stack (r6), so the generators keep their return address in genRet
#   rather than on the stack.
#
# Generators: genCapsW/genCapsB (captures, en passant, all promotions) and genQuietsW/genQuietsB (other
# moves, including castling, which reads the inCheck variable). They clobber all registers.
# attackedByW/attackedByB(r0=target square pointer) returns r0=1 if the square is attacked by that side's
# pieces, else 0. Clobbers r1-r4 (not r5).

BOARD = 0x8100
FLAG_DOUBLE = 0x0008
FLAG_EP = 0x0088
FLAG_CASTLE = 0x8008
FLAG_PROMO = [0x0808, 0x0888, 0x8808, 0x8888]  # Q R B N

WHITE = dict(S='W', own='w', enemyBit=4, emptyBit=6, P=0x24, N=0x25, K=0x26, diag=0x21, orth=0x22, fwd=16,
	attackers='B', castleK=(0, 0x8105, 0x8106, 0x840E), castleQ=(1, 0x8103, 0x8102, 0x8101, 0x840A))
BLACK = dict(S='B', own='b', enemyBit=5, emptyBit=6, P=0x1C, N=0x1D, K=0x1E, diag=0x19, orth=0x1A, fwd=-16,
	attackers='W', castleK=(2, 0x8175, 0x8176, 0xF47E), castleQ=(3, 0x8173, 0x8172, 0x8171, 0xF47A))

KNIGHT = [33, 31, 18, 14, -14, -18, -31, -33]
KING = [17, 16, 15, 1, -1, -15, -16, -17]
DIAG = [15, 17, -15, -17]
ORTH = [16, 1, -1, -16]

out = []
w = out.append
labelCounter = [0]

def newLabel(prefix):
	labelCounter[0] += 1
	return '%s%d' % (prefix, labelCounter[0])

def step(reg, d):
	if d > 0:
		w('inc%s %s' % ('' if d == 1 else d, reg))
	elif d < 0:
		w('dec%s %s' % ('' if d == -1 else -d, reg))

# The first RAY steps of each ray are unrolled (an empty square then costs step, load and skip, with no jump
# back); the rest loop. A ray has at most 7 squares: the 8th step is always off the board, which isn't empty.
import os
RAY = int(os.environ.get('RAY', 1))

def pushCap(make=True):
	# r3 = the move from r2 to r0; made from scratch, as most pieces have no captures (quiet moves use a key kept in r1)
	w('xor r3 r2 129')
	w('shl r3 r3 8')
	w('xor r3 r3 r0')
	if make:
		w('push16 r3')

def rayCaps(side, d, prefix):
	# the first square is read by its offset from the piece (most rays end there), so r0 is only set up after it
	loop = newLabel(prefix + 'Ray')
	hit = loop + 'Hit'
	end = loop + 'End'
	w('load8 r3 r2 %d' % d)
	w('skip6 r3')
	w('jmp %sFirst' % loop)
	w('mov r0 r2')
	w('load8step r3 r0 %d' % (2 * d))
	w('skip6 r3')
	w('jmp ' + hit)
	w('label ' + loop)
	w('load8step r3 r0 %d' % d)
	w('skip6 r3')
	w('jmp ' + hit)
	w('jmp ' + loop)
	w('label %sFirst' % loop)
	w('skip%d r3' % side['enemyBit'])
	w('jmp ' + end)
	w('mov r0 r2')
	step('r0', d)
	pushCap()
	w('jmp ' + end)
	w('label ' + hit)
	w('skip%d r3' % side['enemyBit'])
	w('jmp ' + end)
	pushCap()
	w('label ' + end)

def rayQuiets(side, d, prefix):
	loop = newLabel(prefix + 'Ray')
	end = loop + 'End'
	w('mov r0 r2')
	for k in range(RAY):
		step('r0', d)
		w('load8 r3 r0')
		w('skip6 r3')
		w('jmp ' + end)
		w('xor r3 r0 r1')
		w('push16 r3')
	if RAY < 7:
		w('label ' + loop)
		step('r0', d)
		w('load8 r3 r0')
		w('skip6 r3')
		w('jmp ' + end)
		w('xor r3 r0 r1')
		w('push16 r3')
		w('jmp ' + loop)
	w('label ' + end)

def leaper(side, offsets, bit, prefix):
	# bit: skip bit that must be set in the target byte for a move (enemy bit for captures, 6 for quiets)
	if bit != 6:  # captures: few hits, so the target's address is only made for those
		for o in offsets:
			nxt = newLabel(prefix + 'Leap')
			w('load8 r3 r2 %d' % o)
			w('skip%d r3' % bit)
			w('jmp ' + nxt)
			w('mov r0 r2')
			step('r0', o)
			pushCap()
			w('label ' + nxt)
		return
	w('mov r0 r2')
	cur = 0
	for o in offsets:
		nxt = newLabel(prefix + 'Leap')
		step('r0', o - cur)
		cur = o
		w('load8 r3 r0')
		w('skip%d r3' % bit)
		w('jmp ' + nxt)
		w('xor r3 r0 r1')
		w('push16 r3')
		w('label ' + nxt)

def pushPromos():
	# r3 = plain move
	for f in FLAG_PROMO:
		w('mov r5 %d' % f)
		w('or r5 r3 r5')
		w('push16 r5')

def pieceLoopStart(side, name):
	S = side['S']
	w('; %s%s() - see the top of this file' % (name, S))
	w('label %s%s' % (name, S))
	w('pop16 r5')
	w('store16 genRet r5')
	w('mov r4 %sList' % side['own'])
	w('label %s%sLoop' % (name, S))
	w('load8 r5 r4')
	w('skip7 r5')
	w('jmp %s%sPiece' % (name, S))
	w('jmp %s%sEnd' % (name, S))
	w('label %s%sPiece' % (name, S))
	w('inc r4')
	w('mov r2 %d' % BOARD)
	w('or r2 r2 r5')
	if name == 'genQuiets':
		w('mov r1 129')
		w('xor r1 r5 r1')
		w('shl r1 r1 8')
	w('load8 r5 r2')
	# dispatch on type: bit 2 clear = slider (bit 0 diagonal, bit 1 orthogonal); else P=4 N=5 K=6
	w('skip2 r5')
	w('jmp %s%sSlider' % (name, S))
	w('skip0 r5')
	w('jmp %s%sPawnKing' % (name, S))

def genFunction(side, caps):
	S = side['S']
	name = 'genCaps' if caps else 'genQuiets'
	pre = name + S
	loop = pre + 'Loop'
	pieceLoopStart(side, name)
	bit = side['enemyBit'] if caps else side['emptyBit']
	# knight
	leaper(side, KNIGHT, bit, pre)
	w('jmp ' + loop)
	w('label %sPawnKing' % pre)
	w('skip1 r5')
	w('jmp %sPawn' % pre)
	leaper(side, KING, bit, pre)
	w('jmp ' + loop)
	# pawn
	w('label %sPawn' % pre)
	fwd = side['fwd']
	white = S == 'W'
	if caps:
		promo = pre + 'Promo'
		if white:
			w('mov r3 %d' % (BOARD + 0x60))
			w('cmp r3 r2 r3')
			w('skiplt r3')
		else:
			w('mov r3 %d' % (BOARD + 0x20))
			w('cmp r3 r2 r3')
			w('skipge r3')
		w('jmp ' + promo)
		capL = fwd - 1  # +15 / -17
		capR = fwd + 1  # +17 / -15
		a = newLabel(pre + 'Pawn')
		for off, nxt in ((capL, a), (capR, loop)):
			w('load8 r3 r2 %d' % off)
			w('skip%d r3' % side['enemyBit'])
			w('jmp ' + nxt)
			w('mov r0 r2')
			step('r0', off)
			pushCap()
			w('jmp ' + loop if nxt == loop else 'label ' + a)
		# promotions: captures both ways and the push
		w('label ' + promo)
		w('mov r0 r2')
		cur = 0
		for off, b in ((capL, side['enemyBit']), (fwd, 6), (capR, side['enemyBit'])):
			nxt = newLabel(pre + 'Promo')
			step('r0', off - cur)
			cur = off
			w('load8 r3 r0')
			w('skip%d r3' % b)
			w('jmp ' + nxt)
			pushCap(False)
			pushPromos()
			w('label ' + nxt)
		w('jmp ' + loop)
	else:
		# skip pawns about to promote (done with captures)
		if white:
			w('mov r3 %d' % (BOARD + 0x60))
			w('cmp r3 r2 r3')
			w('skiplt r3')
		else:
			w('mov r3 %d' % (BOARD + 0x20))
			w('cmp r3 r2 r3')
			w('skipge r3')
		w('jmp ' + loop)
		w('mov r0 r2')
		step('r0', fwd)
		w('load8 r3 r0')
		w('skip6 r3')
		w('jmp ' + loop)
		w('xor r3 r0 r1')
		w('push16 r3')
		# double push from the start rank
		if white:
			w('mov r3 %d' % (BOARD + 0x20))
			w('cmp r3 r2 r3')
			w('skiplt r3')
		else:
			w('mov r3 %d' % (BOARD + 0x60))
			w('cmp r3 r2 r3')
			w('skipge r3')
		w('jmp ' + loop)
		step('r0', fwd)
		w('load8 r3 r0')
		w('skip6 r3')
		w('jmp ' + loop)
		w('xor r3 r0 r1')
		w('mov r5 %d' % FLAG_DOUBLE)
		w('or r3 r3 r5')
		w('push16 r3')
		w('jmp ' + loop)
	# sliders
	w('label %sSlider' % pre)
	w('skip0 r5')
	w('jmp %sOrth' % pre)
	for d in DIAG:
		(rayCaps if caps else rayQuiets)(side, d, pre)
	w('label %sOrth' % pre)
	w('skip1 r5')
	w('jmp ' + loop)
	for d in ORTH:
		(rayCaps if caps else rayQuiets)(side, d, pre)
	w('jmp ' + loop)
	# after the piece loop
	w('label %sEnd' % pre)
	if caps:
		# en passant: our pawns that could capture onto epSq
		w('mov r0 epSq')
		w('load16 r0 r0')
		w('cmp r3 r0 r0')
		w('skipneqz r3')
		w('jmp %sDone' % pre)
		w('mov r2 %d' % side['P'])
		w('mov r1 r0')
		first = True
		for off in ((fwd - 1), (fwd + 1)):
			nxt = newLabel(pre + 'Ep')
			if first:
				step('r1', -off)
				first = False
			else:
				step('r1', -2)
			w('load8 r3 r1')
			w('cmp r3 r3 r2')
			w('skipeq r3')
			w('jmp ' + nxt)
			w('mov r3 8')
			w('shl r3 r1 r3')
			w('mov r5 255')
			w('and r5 r0 r5')
			w('or r3 r3 r5')
			w('mov r5 %d' % FLAG_EP)
			w('or r3 r3 r5')
			w('push16 r3')
			w('label ' + nxt)
	else:
		# castling (not out of check; squares between empty; king does not pass through an attacked square;
		# the destination is checked after making the move, like any king move)
		w('mov r0 inCheck')
		w('load8 r0 r0')
		w('cmp r0 r0 r0')
		w('skipeqz r0')
		w('jmp %sDone' % pre)
		w('mov r4 castle')
		w('load8 r4 r4')
		bitK, f, g, moveK = side['castleK']
		bitQ, d, c, b, moveQ = side['castleQ']
		q = pre + 'CastleQ'
		w('skip%d r4' % bitK)
		w('jmp ' + q)
		for sq in (f, g):
			w('mov r0 %d' % sq)
			w('load8 r3 r0')
			w('skip6 r3')
			w('jmp ' + q)
		w('push16 r4')
		w('mov r0 %d' % f)
		w('call attackedBy%s' % side['attackers'])
		w('pop16 r4')
		w('cmp r0 r0 r0')
		w('skipeqz r0')
		w('jmp ' + q)
		w('mov r3 %d' % moveK)
		w('push16 r3')
		w('label ' + q)
		w('skip%d r4' % bitQ)
		w('jmp %sDone' % pre)
		for sq in (d, c, b):
			w('mov r0 %d' % sq)
			w('load8 r3 r0')
			w('skip6 r3')
			w('jmp %sDone' % pre)
		w('mov r0 %d' % d)
		w('call attackedBy%s' % side['attackers'])
		w('cmp r0 r0 r0')
		w('skipeqz r0')
		w('jmp %sDone' % pre)
		w('mov r3 %d' % moveQ)
		w('push16 r3')
	w('label %sDone' % pre)
	w('mov r5 genRet')
	w('load16 r5 r5')
	w('mov r7 r5')
	w('')

def attacked(side):
	# attackedBy<side>: is the square at r0 attacked by side's pieces?
	S = side['S']
	pre = 'attackedBy' + S
	yes = pre + 'Yes'
	w('; %s(r0=square pointer) - see the top of this file' % pre)
	w('label ' + pre)
	# pawns: a pawn of this side on t-fwd-1 or t-fwd+1 attacks t
	fwd = side['fwd']
	w('mov r2 %d' % side['P'])
	w('load8 r3 r0 %d' % -(fwd + 1))
	w('skipneq r3 r2')
	w('jmp ' + yes)
	w('load8 r3 r0 %d' % -(fwd - 1))
	w('skipneq r3 r2')
	w('jmp ' + yes)
	w('mov r2 %d' % side['N'])
	for o in KNIGHT:
		w('load8 r3 r0 %d' % o)
		w('skipneq r3 r2')
		w('jmp ' + yes)
	# sliders: the first non-empty square along each ray
	for mask, val, dirs in ((0xFD, side['diag'], DIAG), (0xFE, side['orth'], ORTH)):
		w('mov r2 %d' % mask)
		w('mov r4 %d' % val)
		for d in dirs:
			loop = newLabel(pre + 'Ray')
			w('load8 r3 r0 %d' % d)
			w('skip6 r3')
			w('jmp %sHit' % loop)
			w('mov r1 r0')
			w('load8step r3 r1 %d' % (2 * d))
			w('skip6 r3')
			w('jmp %sHit' % loop)
			w('label ' + loop)
			w('load8step r3 r1 %d' % d)
			w('skip6 r3')
			w('jmp %sHit' % loop)
			w('jmp ' + loop)
			w('label %sHit' % loop)
			w('and r3 r3 r2')
			w('skipneq r3 r4')
			w('jmp ' + yes)
			w('label %sEnd' % loop)
	# king: a step away from t
	w('load8 r1 %sList' % side['own'])
	w('mov r2 chebTable')
	w('add r2 r2 r0')
	w('sub r2 r2 r1')
	w('mov r3 %d' % ((119 - BOARD) & 0xFFFF))
	w('add r2 r2 r3')
	w('load8 r2 r2')
	w('skipneq r2 1')
	w('jmp ' + yes)
	w('mov r0 0')
	w('ret')
	w('label ' + yes)
	w('mov r0 1')
	w('ret')
	w('')

w('; Generated by tools/gengen.py (edit that, not this).')
w('')
for side in (WHITE, BLACK):
	genFunction(side, True)
	genFunction(side, False)
	attacked(side)
print('\n'.join(out))
