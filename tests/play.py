#!/usr/bin/env python3
# Tests the curses interface (chessplay) in the emulator: types keys, waits for the program to go quiet (waiting
# for a key), and checks the screen, rendered by a small VT100 model, against python-chess.
# Usage: tests/play.py [-v]   (-v prints the screens; needs python-chess and an aosf-emu with tryreadbyte)
import os, re, select, subprocess, sys, time
import chess
here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
emu = os.path.join(os.environ.get('AOS', '/home/dan/Documents/Programming/ArduinoOS'), 'bin/aosf-emu')
verbose = '-v' in sys.argv

class Screen:
	# enough of a VT100 for the interface: cursor moves, clearing, text, attributes (reverse video ignored)
	def __init__(self):
		self.rows = [[' '] * 80 for _ in range(24)]
		self.x = self.y = 0
		self.pending = ''
	def feed(self, data):
		data = self.pending + data
		self.pending = ''
		i = 0
		while i < len(data):
			c = data[i]
			if c == '\x1b':
				m = re.match(r'\x1b\[([0-9;?]*)([A-Za-z])', data[i:])
				if not m:
					self.pending = data[i:]
					return
				args, cmd = m.group(1), m.group(2)
				if cmd == 'H':
					p = [int(v) for v in args.split(';')] if args else [1, 1]
					self.y, self.x = p[0] - 1, p[1] - 1
				elif cmd == 'K':
					for k in range(self.x, 80):
						self.rows[self.y][k] = ' '
				elif cmd == 'J':
					self.rows = [[' '] * 80 for _ in range(24)]
				i += len(m.group(0))
				continue
			if c == '\n':
				self.y, self.x = self.y + 1, 0
			elif 0 <= self.y < 24 and 0 <= self.x < 80:
				self.rows[self.y][self.x] = c
				self.x += 1
			i += 1
	def line(self, y):
		return ''.join(self.rows[y]).rstrip()
	def text(self):
		return '\n'.join(self.line(y) for y in range(24))
	def board(self, black=False):
		# the pieces as a FEN board field
		ranks = []
		for row in range(8):
			s = ''
			for col in range(8):
				c = self.rows[2 + row][3 + col * 3 + 1]
				s += c if c != ' ' else '1'
			if black:
				s = s[::-1]
			ranks.append(s)
		if black:
			ranks = ranks[::-1]
		return chess.Board(re.sub('1+', lambda m: str(len(m.group(0))), '/'.join(ranks)) + ' w - - 0 1').board_fen()
	def panel(self, y):
		return self.line(y)[31:]

class Play:
	def __init__(self):
		self.p = subprocess.Popen([emu, os.path.join(here, 'chessplay')], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
		self.s = Screen()
		self.quiet()
	def quiet(self, t=0.3, limit=60):
		# read output until there's none for t seconds
		end = time.time() + limit
		while time.time() < end:
			r, _, _ = select.select([self.p.stdout], [], [], t)
			if not r:
				return
			d = os.read(self.p.stdout.fileno(), 65536)
			if not d:
				return
			self.s.feed(d.decode('latin1'))
		raise RuntimeError('no quiet')
	def keys(self, k):
		self.p.stdin.write(k.encode('latin1'))
		self.p.stdin.flush()
		self.quiet()
		if verbose:
			print(repr(k)); print(self.s.text())
	def close(self):
		self.p.kill()
		self.p.wait()

fails = 0
def check(name, ok, info=''):
	global fails
	print(('ok   ' if ok else 'FAIL ') + name + ('' if ok else ': ' + info))
	if not ok:
		fails += 1

def lastMove(g):
	m = re.search(r'Last move (\S+)', g.s.panel(9))
	return m.group(1) if m else None

if '-s' in sys.argv:
	pass
# a typed move, the engine's reply (at level 1: depth 1), an illegal move, picking with the cursor, taking back
g = Play()
b = chess.Board()
check('start position', g.s.board() == b.board_fen(), g.s.text())
check('status', g.s.panel(6) == 'Your move', g.s.panel(6))
g.keys('--')
check('level 1', 'Level 1' in g.s.panel(3), g.s.panel(3))
g.keys('e2e4\r')
b.push_uci('e2e4')
reply = lastMove(g)
ok = reply is not None and chess.Move.from_uci(reply) in b.legal_moves
if ok:
	b.push_uci(reply)
check('typed move and reply', ok and g.s.board() == b.board_fen(), g.s.text())
g.keys('e4e6\r')
check('illegal move', g.s.panel(6) == 'Illegal move' and g.s.board() == b.board_fen(), g.s.text())
# cursor: from e2 (the start) left to d2, pick, up twice to d4, move (arrows and ijkl)
g.keys('\x1b[D \x1b[Ai\r')
ok = chess.Move.from_uci('d2d4') in b.legal_moves
b.push_uci('d2d4')
reply = lastMove(g)
ok = ok and reply is not None and chess.Move.from_uci(reply) in b.legal_moves
if ok:
	b.push_uci(reply)
check('cursor move and reply', ok and g.s.board() == b.board_fen(), g.s.text())
g.keys('u')
b.pop(); b.pop()
check('take back', g.s.board() == b.board_fen(), g.s.text())
g.keys('n')
check('new game', g.s.board() == chess.Board().board_fen() and g.s.panel(6) == 'Your move', g.s.text())
# switching sides: the engine plays white, and the board is drawn from black's side
g.keys('s')
b = chess.Board()
reply = lastMove(g)
ok = reply is not None and chess.Move.from_uci(reply) in b.legal_moves
if ok:
	b.push_uci(reply)
check('switch sides', ok and 'You play black' in g.s.panel(3) and g.s.board(black=True) == b.board_fen(), g.s.text())
g.close()

# self-play to the end (s every move, at level 1 and 2), checking each move and the result with python-chess
for level, keys in ((1, '--'), (2, '-')):
	g = Play()
	g.keys(keys)
	b = chess.Board()
	black = False
	result = None
	for ply in range(400):
		g.keys('s')
		black = not black
		m = lastMove(g)
		if m is None or chess.Move.from_uci(m) not in b.legal_moves:
			check('self-play level %d move %d' % (level, ply), False, '%s in %s' % (m, b.fen()))
			break
		b.push_uci(m)
		if g.s.board(black) != b.board_fen():
			check('self-play level %d board' % level, False, g.s.text())
			break
		status = g.s.panel(6)
		if status not in ('Your move', 'Thinking...'):
			result = status
			break
	want = ('Checkmate' if b.is_checkmate() else 'Stalemate' if b.is_stalemate() else
		'50 move' if b.halfmove_clock >= 100 else 'repetition' if b.can_claim_threefold_repetition() else
		'not enough material' if b.is_insufficient_material() else None)
	check('self-play level %d result after %d plies: %s' % (level, len(b.move_stack), result),
		result is not None and want is not None and want in result, 'want %s, board %s, moves %s' % (want, b.fen(), ' '.join(m.uci() for m in b.move_stack)))
	g.close()
sys.exit(1 if fails else 0)
