; chess - a UCI chess engine for ArduinoOS
;
; Files: chess.s (this: RAM layout, constants, start up, command loop), board.s (positions, FEN, make/unmake,
; move strings), gen.s (generated: move generation and attack tests), tables.s (generated: evaluation tables),
; perft.s, search.s.
;
; Board: 0x88, at BoardBase (0x8100), so a square's pointer is BoardBase+sq and its low byte is sq. There are
; 33 bytes of padding either side so that knight jumps from any square stay inside RAM we own. Padding and the
; 0x88 holes look off-board to the generators (see the piece codes). The hole to the right of each square
; (sq+8) holds the list index of the piece on sq.
;
; Piece byte: bits 0-2 type, bit 3 set for black (so piece&15 is a table index: white 1-6, black 9-14),
; bit 4 black piece, bit 5 white piece, bit 6 empty square. Off-board bytes have none of bits 4-6.
;
; Piece lists: wList/bList, 16 squares each plus an 0xFF terminator, with the king always at index 0.
;
; Moves (16 bits): (from<<8)|to with flags in the bits that are always clear in 0x88 squares (3 and 7 of each
; byte). Bit 3 (0x0008) marks a special move, whose kind is in 0x0080, 0x8000 and 0x0800:
; double pawn push 0x0008, en passant 0x0088, castling 0x8008, promotion 0x0808 (queen), 0x0888 (rook),
; 0x8808 (bishop), 0x8888 (knight). 0 is never a valid move.
;
; Scores are from white's point of view in 'score' (material + piece-square, updated incrementally by
; makeMove), and from the side to move's point of view in the search.

require lib/sys/sys.s

; Signal handlers must be in the first 256 bytes
jmp start
label interruptHandler
jmp quit

requireend lib/std/io/fput.s
requireend lib/std/io/fputdec.s
requireend lib/std/int32/int32fput.s
requireend lib/std/int32/int32add.s
requireend lib/std/int32/int32mul.s
requireend lib/std/int32/int32div.s
requireend lib/std/proc/exit.s

requireend board.s
requireend gen.s
requireend perft.s
requireend search.s
requireend tables.s

const BoardBase 33024 ; 0x8100
const BoardEnd 33152 ; 0x8180
const Empty 64

const WB 33
const WR 34
const WQ 35
const WP 36
const WN 37
const WK 38
const BB 25
const BR 26
const BQ 27
const BP 28
const BN 29
const BK 30

const FlagSpecial 8
const FlagDouble 8
const FlagEp 136
const FlagCastle 32776
const FlagPromo 2056
const FlagKindMask 34952 ; 0x8888

const LineBufSize 195

; RAM. The order matters: everything up to padLow must total 0xDF bytes, so that board lands at 0x8100
; (checked at start up). lineBuf takes up the slack.
ab stm 1 ; 0 white to move, 1 black
ab castle 1 ; castling rights: 1 white king side, 2 white queen side, 4 black king side, 8 black queen side
aw epSq 1 ; en passant target square pointer, or 0
aw score 1 ; white's point of view
ab inCheck 1 ; side to move is in check (set before generating quiet moves, for castling)
aw genRet 1 ; return address of the running move generator
aw mkMove 1 ; makeMove/unmakeMove temporaries
aw mkFrom 1
aw mkTo 1
ab mkPiece 1
ab mkCap 1
aw nodes 2 ; 32 bit node/leaf count (big endian, as int32 library)
aw readOffset 2 ; 32 bit offset into stdin, for when it is a file
ab echoOff 1 ; we turned terminal echo off
aw timeStart 1
ab lineBuf LineBufSize
ab padLow 33
ab board 128
ab padHigh 25
ab wList 17
ab wCount 1
ab bList 17
ab bCount 1

db startposFen 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',0
db badLayoutStr 'error: board not at 0x8100\n',0
db unknownStr 'info string unknown command: ',0
db uciStr 'id name ArduinoOS chess\nid author AO-SF\nuciok\n',0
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
; Check the RAM layout
mov r0 board
mov r1 BoardBase
cmp r0 r0 r1
skipneq r0
jmp startLayoutOk
mov r0 badLayoutStr
call puts0
mov r0 1
call exit
label startLayoutOk

; Interrupt (ctrl+c) handler, so that echo is restored
mov r0 SyscallIdRegisterSignalHandler
mov r1 SignalIdInterrupt
mov r2 interruptHandler
syscall

; Initialise
mov r0 echoOff
mov r1 0
store8 r0 r1
mov r0 readOffset
store16 r0 r1
inc2 r0
store16 r0 r1
call boardClear
mov r0 startposFen
call fenParse
call histReset

; Command loop
label commandLoop
call readLine
cmp r1 r0 r0
skipneqz r1
jmp quit ; end of input
mov r0 lineBuf
call skipSpaces
load8 r1 r0
cmp r1 r1 r1
skipneqz r1
jmp commandLoop ; blank line
push16 r0
mov r1 cmdUci
call matchWord
cmp r1 r0 r0
skipeqz r1
jmp commandUci
pop16 r0
push16 r0
mov r1 cmdIsReady
call matchWord
cmp r1 r0 r0
skipeqz r1
jmp commandIsReady
pop16 r0
push16 r0
mov r1 cmdNewGame
call matchWord
cmp r1 r0 r0
skipeqz r1
jmp commandDone
pop16 r0
push16 r0
mov r1 cmdPosition
call matchWord
cmp r1 r0 r0
skipeqz r1
jmp commandPosition
pop16 r0
push16 r0
mov r1 cmdPerft
call matchWord
cmp r1 r0 r0
skipeqz r1
jmp commandPerft
pop16 r0
push16 r0
mov r1 cmdD
call matchWord
cmp r1 r0 r0
skipeqz r1
jmp commandD
pop16 r0
push16 r0
mov r1 cmdGo
call matchWord
cmp r1 r0 r0
skipeqz r1
jmp commandGo
pop16 r0
push16 r0
mov r1 cmdQuit
call matchWord
cmp r1 r0 r0
skipeqz r1
jmp quit
; unknown
mov r0 unknownStr
call puts0
pop16 r0
call puts0
mov r0 '\n'
call putc0
jmp commandLoop

; Each command is entered with the line pointer pushed and r0 pointing after the command word.
label commandDone
pop16 r0
jmp commandLoop

label commandUci
mov r0 uciStr
call puts0
; turn echo off (we are talking to a program)
mov r0 0
call setEcho
mov r0 echoOff
mov r1 1
store8 r0 r1
jmp commandDone

label commandIsReady
mov r0 readyStr
call puts0
jmp commandDone

label commandGo
call goCommand
jmp commandDone

label commandD
call boardPrint
jmp commandDone

label commandPerft
call strToInt
call perftCommand
jmp commandDone

label commandPosition
; position startpos|fen FEN [moves m1 m2 ...]
push16 r0
mov r1 wordStartpos
call matchWord
cmp r1 r0 r0
skipneqz r1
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
jmp commandDone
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
jmp commandDone
label commandPositionMoveLoop
call skipSpaces
load8 r1 r0
cmp r1 r1 r1
skipneqz r1
jmp commandDone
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
cmp r2 r1 r2
skipgt r2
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
jmp commandDone

label quit
mov r0 echoOff
load8 r0 r0
cmp r0 r0 r0
skipneqz r0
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

; readLine() - reads a line from stdin into lineBuf (without the newline/CR), returns r0=length read (0 at the
; end of input). A line too long for lineBuf is discarded (read to its end) and returned as an empty line.
db lineTooLongStr 'info string line too long\n',0
label readLine
call readLineRaw
cmp r2 r0 r0
skipneqz r2
ret ; end of input
cmp r2 r1 r1
skipeqz r2
ret ; whole line
mov r2 LineBufSize
dec r2
cmp r2 r0 r2
skipeq r2
ret ; last line, without a newline
label readLineDiscard
call readLineRaw
cmp r2 r0 r0
skipneqz r2
jmp readLineDiscarded
cmp r2 r1 r1
skipneqz r2
jmp readLineDiscard
label readLineDiscarded
mov r0 lineTooLongStr
call puts0
mov r0 lineBuf
mov r1 0
store8 r0 r1
mov r0 1
ret

; readLineRaw() - one readline syscall into lineBuf; returns r0=bytes read, r1=1 if they ended with a newline.
; Trims the CR/LF. Keeps a 32 bit offset so that stdin can be a file.
label readLineRaw
mov r0 SyscallIdReadLine
mov r1 FdStdin
mov r2 readOffset
mov r3 lineBuf
mov r4 LineBufSize
syscall
push16 r0
; readOffset+=r0
mov r1 readOffset
inc2 r1
load16 r2 r1
add r3 r2 r0
store16 r1 r3
cmp r2 r3 r2
skiplt r2
jmp readLineTrim
dec2 r1
load16 r2 r1
inc r2
store16 r1 r2
; scan to the end (readline null-terminates): note any LF, and cut at the first CR/LF
label readLineTrim
mov r3 0 ; LF seen
mov r4 0 ; first CR/LF
mov r0 lineBuf
label readLineTrimLoop
load8 r1 r0
cmp r2 r1 r1
skipneqz r2
jmp readLineTrimEnd
mov r2 10
cmp r2 r1 r2
skipneq r2
mov r3 1
skipeq r2
jmp readLineTrimNotLf
cmp r2 r4 r4
skipneqz r2
mov r4 r0
label readLineTrimNotLf
mov r2 13
cmp r2 r1 r2
skipeq r2
jmp readLineTrimNext
cmp r2 r4 r4
skipneqz r2
mov r4 r0
label readLineTrimNext
inc r0
jmp readLineTrimLoop
label readLineTrimEnd
cmp r2 r4 r4
skipneqz r2
jmp readLineRawDone
mov r1 0
store8 r4 r1
label readLineRawDone
mov r1 r3
pop16 r0
ret

; skipSpaces(r0=str) - returns r0 advanced past spaces and tabs
label skipSpaces
load8 r1 r0
mov r2 ' '
cmp r2 r1 r2
skipneq r2
jmp skipSpacesNext
mov r2 9
cmp r2 r1 r2
skipeq r2
ret
label skipSpacesNext
inc r0
jmp skipSpaces

; matchWord(r0=str, r1=word) - if str starts with word followed by a space or the end, returns r0=pointer
; after it with spaces skipped, else 0
label matchWord
load8 r2 r1
cmp r3 r2 r2
skipneqz r3
jmp matchWordEnd
load8 r3 r0
cmp r3 r2 r3
skipeq r3
jmp matchWordFail
inc r0
inc r1
jmp matchWord
label matchWordEnd
load8 r2 r0
cmp r3 r2 r2
skipneqz r3
ret
mov r3 ' '
cmp r3 r2 r3
skipeq r3
jmp matchWordFail
jmp skipSpaces
label matchWordFail
mov r0 0
ret

; strToInt(r0=str) - returns r0=unsigned decimal value of the digits at str, r1=pointer after them
label strToInt
mov r1 r0
mov r0 0
label strToIntLoop
load8 r2 r1
mov r3 '0'
sub r2 r2 r3
mov r3 10
cmp r4 r2 r3
skiplt r4
ret
mul r0 r0 r3
add r0 r0 r2
inc r1
jmp strToIntLoop
