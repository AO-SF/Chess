; chess - a UCI chess engine for ArduinoOS: the UCI front end to the engine in core.s (which lists its files)
;
; Files of this front end:
;   chess.s      this: start up, the command loop and the simple commands
;   go.s         the go command: limits and time management
;   ucireport.s  the search's info and bestmove output
;   perft.s      the perft command
;   boardprint.s the d command's board display

require lib/sys/sys.s

; Signal handlers must be in the first 256 bytes
jmp start
label interruptHandler
jmp quit

require core.s

requireend lib/std/int32/int32fput.s
requireend lib/std/int32/int32str.s ; directly, so that its variable comes before layout.s (see there)
requireend lib/std/int32/int32add.s
requireend lib/std/int32/int32mul.s
requireend lib/std/int32/int32div.s
requireend go.s
requireend ucireport.s
requireend perft.s
requireend boardprint.s
requireend tables.s ; (play.s has its own)
requireend layout.s ; last: see the RAM layout in core.s

const RamPad 3 ; see layout.s
const FrontRamSize 0
const FrontRam2Size 0
const LineBufSize 197

ab echoOff 1 ; we turned terminal echo off

db unknownStr 'info string unknown command: ',0
db uciStr 'id name ArduinoOS chess\nid author AO-SF\noption name RamLimit type spin default 1500 min 1000 max 1900\nuciok\n',0
db cmdSetOption 'setoption',0
db wordName 'name',0
db wordRamLimit 'RamLimit',0
db wordValue 'value',0
db readyStr 'readyok\n',0
db cmdUci 'uci',0
db cmdIsReady 'isready',0
db cmdNewGame 'ucinewgame',0
db cmdPosition 'position',0
db cmdGo 'go',0
db cmdQuit 'quit',0
db cmdPerft 'perft',0
db cmdD 'd',0
db wordStartpos 'startpos',0
db wordFen 'fen',0
db wordMoves 'moves',0
db badMoveStr 'info string illegal move: ',0

label start
call coreInit

; Interrupt (ctrl+c) handler, so that echo is restored
mov r0 SyscallIdRegisterSignalHandler
mov r1 SignalIdInterrupt
mov r2 interruptHandler
syscall

mov r0 echoOff
mov r1 0
store8 r0 r1

; ucinewgame: the opening book is probed again (see book.s)
label commandNewGame
call bookReset
jmp commandLoop

; Command loop: read a line, find its first word in commandTable and jump to the handler, which is entered
; with r0 pointing after the word (and any spaces) and returns to commandLoop with a jmp.
dw commandTable cmdUci,commandUci, cmdIsReady,commandIsReady, cmdNewGame,commandNewGame, cmdPosition,commandPosition, wordMoves,commandPositionMoveLoop, cmdGo,commandGo, cmdPerft,commandPerft, cmdD,commandD, cmdSetOption,commandSetOption, cmdQuit,quit, 0
label commandLoop
; the stack starts afresh above the line buffer for each command
mov r6 lineBuf
mov r0 LineBufSize
add r6 r6 r0
call readLine
skipneq r0 0
jmp quit ; end of input
mov r0 lineBuf
call skipSpaces
load8 r1 r0
cmp r1 r1 r1
skipneqz r1
jmp commandLoop ; blank line
mov r2 commandTable
label commandFind
load16 r1 r2
cmp r3 r1 r1
skipneqz r3
jmp commandUnknown
push16 r0
push16 r2
call matchWord
pop16 r2
cmp r1 r0 r0
skipeqz r1
jmp commandFound
pop16 r0
inc4 r2
jmp commandFind
label commandFound
dec2 r6 ; drop the line pointer
inc2 r2
load16 r2 r2
mov r7 r2 ; jump to the handler
label commandUnknown
push16 r0
mov r0 unknownStr
call puts0
pop16 r0
call puts0
mov r0 '\n'
call putc0
jmp commandLoop

; uci: identify ourselves. We are talking to a program from now on, so turn the terminal's echo off.
label commandUci
mov r0 uciStr
call puts0
mov r0 0
call setEcho
mov r0 echoOff
mov r1 1
store8 r0 r1
jmp commandLoop

; setoption name RamLimit value N (others are ignored)
label commandSetOption
mov r1 wordName
call matchWord
cmp r1 r0 r0
skipneqz r1
jmp commandLoop
mov r1 wordRamLimit
call matchWord
cmp r1 r0 r0
skipneqz r1
jmp commandLoop
mov r1 wordValue
call matchWord
cmp r1 r0 r0
skipneqz r1
jmp commandLoop
call strToInt
call setRamLimit
jmp commandLoop

label commandIsReady
mov r0 readyStr
call puts0
jmp commandLoop

; go: parse the limits, then search with the stack starting at the line buffer, which isn't needed any more
label commandGo
call goCommand
mov r6 lineBuf
call rootSearch
jmp commandLoop

label commandD
call boardPrint
jmp commandLoop

label commandPerft
call strToInt
call perftCommand
jmp commandLoop

; position startpos|fen FEN [moves m1 m2 ...]: set up the position, then make each move, recording the
; positions' hash keys for repetition detection. A move that isn't legal here stops the list there.
; moves m1 m2 ... is a command too, for more moves from there than fit in the terminal's 128 byte input buffer (tools/bridge.py
; uses it): it enters at commandPositionMoveLoop.
label commandPosition
push16 r0
mov r1 wordStartpos
call matchWord
skipneq r0 0
jmp commandPositionFen
dec2 r6 ; drop saved pointer
push16 r0
mov r0 startposFen
call fenParse
pop16 r0
jmp commandPositionMoves
label commandPositionFen
pop16 r0
mov r1 wordFen
call matchWord
cmp r1 r0 r0
skipneqz r1
jmp commandLoop
call fenParse ; returns pointer after the FEN in r0
label commandPositionMoves
push16 r0
call histReset
pop16 r0
call skipSpaces
mov r1 wordMoves
call matchWord
cmp r1 r0 r0
skipneqz r1
jmp commandLoop
label commandPositionMoveLoop
call skipSpaces
load8 r1 r0
cmp r1 r1 r1
skipneqz r1
jmp commandLoop
push16 r0
call moveFromStr ; r0=move or 0
cmp r1 r0 r0
skipneqz r1
jmp commandPositionBadMove
call makeMove
call histPush
pop16 r0
inc4 r0
label commandPositionSkipWord ; skip the rest of the move (a promotion letter)
load8 r1 r0
mov r2 ' '
skipgt r1 r2
jmp commandPositionMoveLoop
inc r0
jmp commandPositionSkipWord
label commandPositionBadMove
mov r0 badMoveStr
call puts0
pop16 r0
call puts0
mov r0 '\n'
call putc0
jmp commandLoop

; quit (also the end of input and ctrl+c): restore the echo if we turned it off
label quit
load8 r0 echoOff
skipneq r0 0
jmp quitExit
mov r0 1
call setEcho
label quitExit
mov r0 0
call exit

; setEcho(r0=1/0) - terminal echo on/off
label setEcho
mov r3 r0
mov r0 SyscallIdIoctl
mov r1 FdStdout
mov r2 SyscallIoctlCmdTtyS0SetEcho
syscall
ret
