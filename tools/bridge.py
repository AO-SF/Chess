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
    /usr/games/chess; /media/chess for --kernel)
  - drops shell prompts, echoed input and kernel log lines from the engine's output
  - rewrites 'position startpos moves ...' as 'position fen ... moves ...' with only the last few moves (lines
    over 127 characters are cut short by the board's terminal), using python-chess
  - sends one command at a time: after 'position' it sends 'isready' and waits for 'readyok', and while a 'go' is
    running it holds further input until 'bestmove' (the board's input buffer is small and the engine does not
    read input while searching; 'stop' and 'ponderhit' are dropped)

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
			data = self.read()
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

def to_fen(line, limit=127, history=7):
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
	ARGS = ap.parse_args()

	shell = True
	if ARGS.serial:
		conn = SerialConn(ARGS.serial, ARGS.baud)
		command = ARGS.command or '/usr/games/chess'
	elif ARGS.tcp:
		host, _, port = ARGS.tcp.partition(':')
		conn = TcpConn(host, int(port or 2323))
		command = ARGS.command or '/usr/games/chess'
	elif ARGS.kernel:
		import tempfile, shutil
		work = tempfile.mkdtemp(prefix='chessbridge')
		shutil.copy(os.path.join(AOS, 'eeprom'), work)
		conn = ProcConn([os.path.join(AOS, 'bin/kernel'), '--fast', '--noecho', '--mountfile', '/media/chess',
			os.path.abspath(ARGS.engine)], cwd=work)
		command = ARGS.command or '/media/chess'
	else:
		conn = ProcConn([os.path.join(AOS, 'bin/aosf-emu'), os.path.abspath(ARGS.engine)])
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
	def out(line):
		sys.stdout.write(line + '\n')
		sys.stdout.flush()
	while True:
		item = conn.lines.get()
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
			if waiting and l.startswith(waiting):
				waiting = None
				if l.startswith('readyok') and held and held[0] == '#isready-internal':
					held.pop(0)
					l = None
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
				cmd = to_fen(cmd)
				conn.send_line(cmd)
				conn.send_line('isready')
				waiting = 'readyok'
				held.insert(0, '#isready-internal')
				continue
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
