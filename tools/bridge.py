#!/usr/bin/env python3
"""UCI bridge: makes the engine running inside ArduinoOS look like a normal UCI engine to a GUI (cutechess-cli,
Arena, lichess-bot...). The GUI talks UCI on this script's stdin/stdout.

Connections:
  --serial /dev/ttyACM0   the board over USB serial (needs pyserial). Note that opening the port usually resets
                          the board, so the bridge waits for the shell prompt (up to --boot-wait seconds).
  --tcp HOST[:PORT]       the board over WiFi, via telnetd (default port 2323); give --password
  --kernel                the PC build of ArduinoOS (bin/kernel --fast), with the engine mounted at /media/chess
  --emu                   the standalone emulator (bin/aosf-emu), no shell at all (quickest, for testing)

What it does:
  - logs in (tcp), waits for the shell prompt, then types the engine's command (--command, default
    chess, found on PATH; /media/chess for --kernel)
  - drops shell prompts, echoed input and kernel log lines from the engine's output
  - rewrites 'position startpos moves ...' as 'position fen ... moves ...' with only the moves which matter for
    repetitions, using python-chess; those which don't fit (the board's terminal buffers only 128 bytes of input)
    follow in 'moves ...' lines, or are left out if the engine doesn't know that command
  - sends one command at a time: after 'position' it sends 'isready' and waits for 'readyok' (sending both again if it
    doesn't come), and while a 'go' is
    running it holds further input until 'bestmove' (the board's input buffer is small and the engine does not
    read input while searching; 'stop' and 'ponderhit' are dropped)

Board-time games in the emulator (--emu --board-clock --tc BASE+INC): aosf-emu's clock then runs at the speed the
board would, and the bridge keeps the engine's game clock itself, in board time: it replaces the time arguments
of each 'go' with its own clock (for both sides; the engine only reads its own), charges each move the time the
engine reports in its last 'info ... time T' line, and adds the increment. Run the GUI with no time control
(e.g. fastchess tc=inf). A flag fall is logged to stderr and counted in --flags FILE, and the clock carries on
from 0 (the game isn't lost).

Example: cutechess-cli -engine cmd="python3 tools/bridge.py --serial /dev/ttyACM0" name=arduino ...
"""
import argparse, os, queue, re, socket, subprocess, sys, threading, time

AOS = os.environ.get('AOS', '/home/dan/Documents/Programming/ArduinoOS')
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KERNEL_LOG = re.compile(r'^\s*\d+:\d\d:\d\d:\d\d:\d\d\d\s+(INFO|WARNING|ERROR|DEBUG|FATAL)\b')
PROMPT = re.compile(r'^(\S*\$ )+')
UCI_START = ('id ', 'uciok', 'readyok', 'bestmove', 'info', 'option')

def log(msg):
	if ARGS.log:
		with open(ARGS.log, 'a') as f:
			f.write('%.3f %s\n' % (time.time(), msg))

class Conn:
	"""Byte stream to the board/emulator with a line reader."""
	def __init__(self):
		self.lines = queue.Queue()
		self.buf = b''
		self.partial = ''
	def feed(self, data):
		self.buf += data
		while True:
			i = self.buf.find(b'\n')
			if i < 0:
				break
			line = self.buf[:i].decode('latin-1').rstrip('\r')
			self.buf = self.buf[i + 1:]
			self.lines.put(line)
	def pending_text(self):
		return self.buf.decode('latin-1')
	def reader(self):
		while True:
			try:
				data = self.read()
			except Exception as e:  # e.g. the board was reset or unplugged: end the bridge rather than hang
				log('read failed: %s' % e)
				sys.stderr.write('bridge: connection lost: %s\n' % e)
				data = None
			if not data:
				self.lines.put(None)
				return
			self.feed(data)
	def start(self):
		threading.Thread(target=self.reader, daemon=True).start()
	def send_line(self, line):
		log('> ' + line)
		self.write((line + self.eol).encode('latin-1'))
	def wait_for_text(self, pattern, timeout):
		"""Waits until the unterminated tail of the output (e.g. a prompt) matches pattern."""
		end = time.time() + timeout
		while time.time() < end:
			while not self.lines.empty():
				l = self.lines.get()
				if l is None:
					return False
				log('< ' + l)
				if re.search(pattern, l):
					return True
			if re.search(pattern, self.pending_text()):
				return True
			time.sleep(0.05)
		return False

class SerialConn(Conn):
	eol = '\n'
	def __init__(self, port, baud):
		super().__init__()
		import serial
		self.s = serial.Serial(port, baud, timeout=0.1)
	def read(self):
		while True:
			d = self.s.read(256)
			if d:
				return d
	def write(self, b):
		self.s.write(b)
		self.s.flush()

class TcpConn(Conn):
	eol = '\r\n'
	def __init__(self, host, port):
		super().__init__()
		self.s = socket.create_connection((host, port))
	def read(self):
		return self.s.recv(256)
	def write(self, b):
		self.s.sendall(b)

class ProcConn(Conn):
	eol = '\n'
	def __init__(self, cmd, cwd=None):
		super().__init__()
		self.p = subprocess.Popen(cmd, cwd=cwd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
	def read(self):
		return self.p.stdout.read1(256) if hasattr(self.p.stdout, 'read1') else os.read(self.p.stdout.fileno(), 256)
	def write(self, b):
		self.p.stdin.write(b)
		self.p.stdin.flush()
	def close(self, shutdown):
		try:
			if shutdown:
				self.send_line('shutdown')
				self.p.wait(10)
		except Exception:
			pass
		if self.p.poll() is None:
			self.p.terminate()
			try:
				self.p.wait(5)
			except Exception:
				self.p.kill()

# The board's terminal buffers 128 bytes of input, newlines included, and drops the rest. The 'isready' sent right
# after a position can arrive before the engine has read the position, so both have to fit.
POSITION_MAX = 128 - len('isready\n') - len('\n')
READY_TIMEOUT = 5  # seconds without a readyok after a position before both are sent again (it takes ~0.3 s)
READY_RETRIES = 5

def to_fen(line, limit=POSITION_MAX, history=15):
	"""position startpos/fen ... moves ... -> position fen F [moves ...]: the FEN of a recent position plus the
	moves since, as many as fit (up to history, and no further back than the last capture or pawn move) so that
	the engine can see repetitions."""
	words = line.split()
	if 'moves' not in words:
		return line
	import chess
	i = words.index('moves')
	if words[1] == 'startpos':
		board = chess.Board()
	else:
		board = chess.Board(' '.join(words[2:i]))
	for m in words[i + 1:]:
		board.push_uci(m)
	k = min(history, board.halfmove_clock, len(board.move_stack))
	while k > 0:
		b = board.copy()
		moves = [b.pop().uci() for _ in range(k)][::-1]
		cmd = 'position fen %s moves %s' % (b.fen(), ' '.join(moves))
		if len(cmd) <= limit:
			return cmd
		k -= 1
	return 'position fen ' + board.fen()

HISTORY = 31  # moves: the engine keeps 32 positions (HistMax in history.s), the current one included

def position_lines(line, limit=POSITION_MAX):
	"""Like to_fen, but with all the moves the engine can use for repetitions: a position line and as many
	'moves ...' lines as the rest need."""
	words = to_fen(line, limit=10000, history=HISTORY).split()
	if 'moves' not in words:
		return [' '.join(words)]
	i = words.index('moves')
	lines = [' '.join(words[:i + 1])]
	for m in words[i + 1:]:
		if len(lines[-1]) + 1 + len(m) > limit:
			lines.append('moves')
		lines[-1] += ' ' + m
	return lines

def main():
	global ARGS
	ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
	g = ap.add_mutually_exclusive_group(required=True)
	g.add_argument('--serial')
	g.add_argument('--tcp')
	g.add_argument('--kernel', action='store_true')
	g.add_argument('--emu', action='store_true')
	ap.add_argument('--baud', type=int, default=115200)
	ap.add_argument('--password', default='')
	ap.add_argument('--command')
	ap.add_argument('--engine', default=os.path.join(ROOT, 'chess'), help='engine binary (--kernel/--emu)')
	ap.add_argument('--boot-wait', type=float, default=15)
	ap.add_argument('--log', help='append the traffic to this file')
	ap.add_argument('--board-clock', action='store_true', help='(--emu) run aosf-emu with its board-speed clock')
	ap.add_argument('--book', default=os.path.join(ROOT, 'book.bin'),
		help='(--emu) the opening book file given to the engine (on the board it is read from the SD card)')
	ap.add_argument('--tc', help='keep a game clock in engine time: BASE+INC in seconds, e.g. 300+3')
	ap.add_argument('--flags', help='append a line to this file for each flag fall (with --tc)')
	ARGS = ap.parse_args()

	shell = True
	if ARGS.serial:
		conn = SerialConn(ARGS.serial, ARGS.baud)
		command = ARGS.command or 'chess'
	elif ARGS.tcp:
		host, _, port = ARGS.tcp.partition(':')
		conn = TcpConn(host, int(port or 2323))
		command = ARGS.command or 'chess'
	elif ARGS.kernel:
		import tempfile, shutil
		work = tempfile.mkdtemp(prefix='chessbridge')
		shutil.copy(os.path.join(AOS, 'eeprom'), work)
		conn = ProcConn([os.path.join(AOS, 'bin/kernel'), '--fast', '--noecho', '--mountfile', '/media/chess',
			os.path.abspath(ARGS.engine)], cwd=work)
		command = ARGS.command or '/media/chess'
	else:
		conn = ProcConn([os.path.join(AOS, 'bin/aosf-emu')] + (['--board-clock'] if ARGS.board_clock else []) +
			[os.path.abspath(ARGS.engine)] + ([os.path.abspath(ARGS.book)] if ARGS.book else []))
		shell = False
		command = None
	conn.start()

	if ARGS.tcp:
		conn.wait_for_text(r'password: ?$', 20)
		conn.send_line(ARGS.password)
	if shell:
		conn.send_line('')
		if not conn.wait_for_text(r'\$ ?$', ARGS.boot_wait):
			sys.stderr.write('bridge: no shell prompt\n')
		conn.send_line(command)

	# GUI lines go into the same queue as the engine's, as ('gui', line), so the main loop just blocks on it
	def gui_reader():
		for line in sys.stdin:
			conn.lines.put(('gui', line.strip()))
		conn.lines.put(('gui', 'quit'))
	threading.Thread(target=gui_reader, daemon=True).start()

	try:
		run(conn, shell)
	finally:
		if isinstance(conn, ProcConn):
			conn.close(shutdown=ARGS.kernel)
		if ARGS.kernel:
			import shutil
			shutil.rmtree(work, ignore_errors=True)

def run(conn, shell):
	waiting = None  # 'readyok', 'bestmove' or 'uciok' while a command is in progress
	started = not shell  # seen the engine's first UCI output (anything before is shell noise)
	held = []  # GUI commands not sent yet (one command at a time goes to the engine)
	# the game clock (--tc): ms left, the increment, and the engine's latest reported search time
	tcBase = tcInc = 0
	if ARGS.tc:
		b, _, i = ARGS.tc.partition('+')
		tcBase, tcInc = int(float(b) * 1000), int(float(i or 0) * 1000)
	clock = tcBase
	lastTime = 0
	position = None  # the GUI's last position command, while the engine is being sent it
	more = []  # the lines of it still to send, each once the one before has had its readyok
	longHistory = True  # until the engine turns out not to know the moves command
	retries = 0
	def out(line):
		sys.stdout.write(line + '\n')
		sys.stdout.flush()
	while True:
		try:
			item = conn.lines.get(timeout=READY_TIMEOUT if position else None)
		except queue.Empty:
			if retries == READY_RETRIES:
				sys.stderr.write('bridge: no readyok from the engine, giving up\n')
				return
			retries += 1
			log('no readyok: sending the position again')
			more = []
			conn.send_line(to_fen(position))  # in one line, which is right whatever arrived before
			conn.send_line('isready')
			continue
		if item is None:
			return  # the engine's output ended
		if isinstance(item, tuple):
			held.append(item[1])
		else:
			line = item
			log('< ' + line)
			if KERNEL_LOG.match(line):
				continue
			l = PROMPT.sub('', line)  # output can follow a shell prompt on the same line
			if not started:
				if not any(l.startswith(s) for s in UCI_START):
					continue
				started = True
			if l.endswith('$ ') or l.endswith('$'):
				continue
			if ARGS.tc and l.startswith('info'):
				m = re.search(r' time (\d+)', l)
				if m:
					lastTime = int(m.group(1))
			if ARGS.tc and l.startswith('bestmove'):
				clock -= lastTime
				if clock < 0:
					log('flag fall: %d ms over' % -clock)
					sys.stderr.write('bridge: flag fall, %d ms over\n' % -clock)
					if ARGS.flags:
						with open(ARGS.flags, 'a') as f:
							f.write('%s %d\n' % (os.path.basename(ARGS.engine), -clock))
					clock = 0
				clock += tcInc
			if position and l.startswith('info string unknown command: moves'):
				longHistory = False
				more = [to_fen(position)]
				continue
			if position and more and l.startswith('readyok'):
				conn.send_line(more.pop(0))
				conn.send_line('isready')
				continue
			if waiting and l.startswith(waiting):
				waiting = None
				if l.startswith('readyok') and held and held[0] == '#isready-internal':
					held.pop(0)
					l = None
					position = None
			if l is not None:
				out(l)
		# send what we can
		while held and waiting is None:
			cmd = held.pop(0)
			if cmd == '#isready-internal':
				continue
			if not cmd or cmd in ('stop', 'ponderhit'):
				continue
			if cmd.startswith('position'):
				position = cmd
				more = position_lines(cmd) if longHistory else [to_fen(cmd)]
				retries = 0
				conn.send_line(more.pop(0))
				conn.send_line('isready')
				waiting = 'readyok'
				held.insert(0, '#isready-internal')
				continue
			if cmd == 'ucinewgame':
				clock = tcBase
			if ARGS.tc and cmd.startswith('go'):
				cmd = 'go wtime %d btime %d winc %d binc %d' % (clock, clock, tcInc, tcInc)
				lastTime = 0
			conn.send_line(cmd)
			if cmd == 'quit':
				time.sleep(0.5)
				return
			if cmd == 'isready':
				waiting = 'readyok'
			elif cmd.startswith('go'):
				waiting = 'bestmove'
			elif cmd == 'uci':
				waiting = 'uciok'

if __name__ == '__main__':
	main()
