; chessplay - play chess against the engine on a VT100 terminal: the full screen front end to the engine in
; core.s (which lists its files). One process: the interface and the engine share the RAM, and the interface
; reads keys (in raw mode) between the engine's moves, and polls for one while it thinks (any key makes it move
; now).
;
; Screen: the board on the left (dark squares in reverse video, white pieces in capitals, the cursor as [ ],
; the picked square as < >), and on the right the game's state, the engine's thinking and the keys.
; Output is queued in frontRam2 and written in one syscall at a time (outFlush).
;
; The game's moves are kept (in frontRam, up to MaxPlies) so that taking a move back replays the game from the
; start. Past MaxPlies the game goes on, but moves can no longer be taken back.

require lib/sys/sys.s

; Signal handlers must be in the first 256 bytes
jmp start
label interruptHandler
jmp quit

require core.s

requireend layout.s ; last: see the RAM layout in core.s

const RamPad 10 ; see layout.s
const MaxPlies 128
const OutBufSize 64
const FrontRamSize 256 ; frontRam: the game's moves (2*MaxPlies bytes)
const FrontRam2Size 64 ; frontRam2: the output buffer (OutBufSize)
const LineBufSize 2 ; (no lines are read: lineBuf is only where the search's stack starts)
const PlayRamLimit 1600 ; RAM for the search (the RamLimit option of the UCI engine)
const NoSq 255
const BoardX 3 ; screen position of the board's top left square
const BoardY 2
const PanelX 31 ; the text on the right
const LevelMax 6


ab playerSide 1 ; the side the player has: 0 white, 1 black (the board is drawn from their side)
ab level 1 ; 1-LevelMax (see levelDepth/levelTime)
ab curSq 1 ; the cursor's square (0x88)
ab selSq 1 ; the picked square, or NoSq
ab gameOver 1
ab plyCount 1 ; moves in frontRam (they start from the start position)
ab histFull 1 ; more than MaxPlies moves were played: no taking back
ab halfMoves 1 ; for the 50 move rule
ab typeLen 1 ; a move being typed: its length and characters
ab typeBuf 6
ab outLen 1
ab keyByte 1
aw clockW 1 ; seconds each side has used
aw clockB 1
aw turnStart 1 ; when the side to move started (seconds)
aw scanPtr 1 ; legal move scans
aw scanBase 1
aw lastMove 1 ; the last move played (0 at the start)
aw playBookCount 1 ; the book's size (bookCount, which engineMove sets to 0 once the game has left the book)
ab bookOut 1 ; the game has left the book (a search with a time limit found no book move)
ab bookUsed 1 ; this search's move came from the book

db titleStr 'ArduinoOS chess',0
db youWhiteStr 'You play white',0
db youBlackStr 'You play black',0
db levelStr '   Level ',0
db levelDescs ' depth 1 ',0,' depth 2 ',0,' 3 s/move',0,' 10 s    ',0,' 30 s    ',0,' 60 s    ',0
db levelDepth 0,1,2,40,40,40,40
dw levelTime 0,0,0,3000,10000,30000,60000
db clockStr 'Time used: white ',0
db clockBlackStr '  black ',0
db helpStr1 'Arrows/ijkl move, Enter/space pick',0
db helpStr2 'or type a move (e2e4, e7e8n) Enter',0
db helpStr3 'u take back  s switch sides',0
db helpStr4 '+/- level  n new game  q quit',0
db helpStr5 'Any key while I think: move now',0
db yourMoveStr 'Your move',0
db thinkingStr 'Thinking...',0
db illegalStr 'Illegal move',0
db noTakeBackStr 'Can',39,'t take back',0
db mateYouStr 'Checkmate: you win!',0
db mateMeStr 'Checkmate: I win',0
db stalemateStr 'Stalemate: draw',0
db fiftyStr 'Draw by the 50 move rule',0
db repetitionStr 'Draw by repetition',0
db materialStr 'Draw: not enough material',0
db bookStr 'book move',0
db depthStr 'depth ',0
db scoreStr '  score ',0
db lastStr 'Last move ',0
db typedStr '> ',0
db escClearEol 27,'[K',0
db escReverse 27,'[7m',0
db escNormal 27,'[0m',0
db escClearScreen 27,'[0m',27,'[2J',0
db escHideCursor 27,'[?25l',0
db escShowCursor 27,'[?25h',0
db fileLetters 'abcdefgh',0

label start
mov r6 lineBuf ; our stack (as in mainLoop)
inc2 r6
call coreInit
mov r0 PlayRamLimit
call setRamLimit
load16 r0 bookCount
store16 playBookCount r0
; Interrupt (ctrl+c) handler, so that the terminal is restored
mov r0 SyscallIdRegisterSignalHandler
mov r1 SignalIdInterrupt
mov r2 interruptHandler
syscall
mov r0 1
call setRaw
mov r0 0
call setEcho
mov r0 outLen
mov r1 0
store8 r0 r1
store8 playerSide r1
store8 histFull r1
mov r0 level
mov r1 3
store8 r0 r1
call newGame

; The main loop: the engine moves when it's its turn, otherwise a key is read and handled. The stack starts
; afresh each time round (at lineBuf, the end of our variables).
label mainLoop
mov r6 lineBuf
inc2 r6
load8 r0 gameOver
skipeq r0 0
jmp mainLoopKey
load8 r0 stm
load8 r1 playerSide
skipeq r0 r1
jmp engineMove
label mainLoopKey
call outFlush
call readKey
call handleKey
jmp mainLoop

; quit (q and ctrl+c): put the terminal back as it was
label quit
mov r0 escClearScreen
call outStr
mov r0 escShowCursor
call outStr
mov r0 0
mov r1 0
call outMoveTo
call outFlush
mov r0 0
call setRaw
mov r0 1
call setEcho
mov r0 0
call exit

; setRaw(r0=1/0) / setEcho(r0=1/0) - terminal raw mode and echo on/off
label setRaw
mov r2 SyscallIoctlCmdTtyS0SetRaw
jmp ttyIoctl
label setEcho
mov r2 SyscallIoctlCmdTtyS0SetEcho
label ttyIoctl
mov r3 r0
mov r0 SyscallIdIoctl
mov r1 FdStdout
syscall
ret

; readKey() - waits for a key, returning r0
label readKey
mov r0 SyscallIdRead
mov r1 FdStdin
mov r2 0
mov r3 keyByte
mov r4 1
syscall
skipneq r0 0
jmp readKeyNone
load8 r0 keyByte
ret
label readKeyNone
jmp readKey ; interrupted: try again

; ---- game state ----

; newGame() - the start position, clocks at 0, and a fresh screen
label newGame
mov r0 0
store8 histFull r0
call replay
mov r0 0
store16 clockW r0
store16 clockB r0
call setCursorHome
jmp drawScreen

; setCursorHome() - the cursor on the player's e pawn square, nothing picked
label setCursorHome
mov r0 20 ; e2
load8 r1 playerSide
skipeq r1 0
mov r0 100 ; e7
store8 curSq r0
mov r0 NoSq
store8 selSq r0
mov r0 0
store8 typeLen r0
ret

; replay(r0=plies) - sets up the start position and replays that many of the game's moves
label replay
push16 r0
mov r0 startposFen
call fenParse
call histReset
pop16 r2
mov r0 0
store16 lastMove r0
store8 bookOut r0
store8 plyCount r0
store8 halfMoves r0
store8 gameOver r0
mov r3 frontRam
label replayLoop
skipneq r2 0
jmp replayDone
load16 r0 r3
push16 r2
push16 r3
call playMove
pop16 r3
pop16 r2
inc2 r3
dec r2
jmp replayLoop
label replayDone
call checkEnd
jmp startTurn

; startTurn() - the clock of the side to move starts now
label startTurn
mov r0 SyscallIdTimeMonotonic16s
syscall
store16 turnStart r0
ret

; chargeClock() - adds the time since startTurn to the side to move's clock
label chargeClock
mov r0 SyscallIdTimeMonotonic16s
syscall
load16 r1 turnStart
sub r0 r0 r1
mov r2 clockW
load8 r1 stm
skipeq r1 0
mov r2 clockB
load16 r1 r2
add r1 r1 r0
store16 r2 r1
ret

; playMove(r0=move) - makes a move in the game: records it, keeps the 50 move count and the repetition history
label playMove
store16 lastMove r0
; record it
load8 r1 plyCount
skiplt r1 MaxPlies
jmp playMoveFull
mov r2 frontRam
add r2 r2 r1
add r2 r2 r1
store16 r2 r0
inc r1
store8 plyCount r1
jmp playMoveRecorded
label playMoveFull
mov r1 1
store8 histFull r1
label playMoveRecorded
; 50 move count: reset by a pawn move or a capture
load8 r1 halfMoves
inc r1
shr r2 r0 8
and r2 r2 119
mov r5 BoardBase
or r2 r2 r5
load8 r2 r2
and r2 r2 7
skipneq r2 4 ; a pawn
mov r1 0
and r2 r0 119
mov r5 BoardBase
or r2 r2 r5
load8 r2 r2
skip6 r2 ; empty: not a capture
mov r1 0
store8 halfMoves r1
call makeMove
jmp histPush

; legalMove(r0=pseudo-legal move) - returns r0=1 if the move doesn't leave the mover's king attacked
label legalMove
push16 r0
call stateSave
call makeMove
push16 r0
call moverInCheck
pop16 r1
push16 r0
mov r0 r6
dec18 r0 ; the move, below the in check flag and the state
load16 r0 r0
call unmakeMove
pop16 r2 ; in check
call stateRestore
pop16 r0
mov r0 1
skipeq r2 0
mov r0 0
ret

; anyLegalMove() - returns r0=1 if the side to move has a legal move
label anyLegalMove
call sideInCheck
store8 inCheck r0
store16 scanBase r6
call genCaps
call genQuiets
load16 r0 scanBase
store16 scanPtr r0
label anyLegalMoveLoop
load16 r1 scanPtr
skiplt r1 r6
jmp anyLegalMoveNone
load16 r0 r1
inc2 r1
store16 scanPtr r1
call legalMove
skipneq r0 0
jmp anyLegalMoveLoop
label anyLegalMoveNone
load16 r6 scanBase
ret

; checkEnd() - sets gameOver (and shows why) if the game has ended: mate, stalemate, the 50 move rule, a
; threefold repetition, or too little material for a mate (only kings, and at most one knight or bishop)
label checkEnd
call anyLegalMove
skipeq r0 0
jmp checkEndMoves
call sideInCheck
mov r1 stalemateStr
skipeq r0 0
jmp checkEndMate
jmp checkEndOver
label checkEndMate
mov r1 mateYouStr
load8 r0 stm
load8 r2 playerSide
skipneq r0 r2
mov r1 mateMeStr
jmp checkEndOver
label checkEndMoves
mov r1 fiftyStr
load8 r0 halfMoves
skiplt r0 100
jmp checkEndOver
; repetition: the position (histKeys[0]) twice more 2, 4 or 6 plies back
mov r1 repetitionStr
mov r0 histKeys
load16 r2 r0
mov r3 0
load8 r4 histCount
inc4 r0
skiplt r4 3
jmp checkEndRep6
jmp checkEndMaterial
label checkEndRep6
load16 r5 r0
skipneq r5 r2
inc r3
inc4 r0
skiplt r4 5
jmp checkEndRep10
jmp checkEndRepCount
label checkEndRep10
load16 r5 r0
skipneq r5 r2
inc r3
inc4 r0
skiplt r4 7
jmp checkEndRep14
jmp checkEndRepCount
label checkEndRep14
load16 r5 r0
skipneq r5 r2
inc r3
label checkEndRepCount
skiplt r3 2
jmp checkEndOver
label checkEndMaterial
; no pawns (pm0-pm15 all 0) and phase<=1
mov r1 materialStr
load8 r0 phase
skiple r0 1
ret
mov r0 pm0
mov r2 16
label checkEndPawns
load8 r3 r0
skipeq r3 0
ret
inc r0
dec r2
skipeq r2 0
jmp checkEndPawns
label checkEndOver
mov r0 gameOver
mov r2 1
store8 r0 r2
mov r0 r1
jmp setStatus

; ---- the engine's move ----

label engineMove
mov r0 thinkingStr
call setStatus
mov r0 PanelX
mov r1 7
call outMoveTo
mov r0 escClearEol
call outStr
call outFlush
; limits from the level: a depth, or a time with a soft limit at half (no node limit)
load8 r0 level
mov r1 levelDepth
add r1 r1 r0
load8 r1 r1
store8 depthLimit r1
mov r1 levelTime
add r1 r1 r0
add r1 r1 r0
load16 r1 r1
store16 timeLimit r1
shr r1 r1 1
store16 softLimit r1
mov r0 nodeLimit
mov r1 0
store16 r0 r1
inc2 r0
store16 r0 r1
; the book (a read of the SD card, ~0.2 s on the board), until a search finds no move in it
store8 bookUsed r1
load16 r0 playBookCount
load8 r1 bookOut
skipeq r1 0
mov r0 0
store16 bookCount r0
call rootSearch
load16 r0 timeLimit
skipneq r0 0
jmp engineMoveBookDone ; (the book is only used with a time limit)
load8 r0 bookUsed
skipeq r0 0
jmp engineMoveBookDone
mov r0 1
store8 bookOut r0
label engineMoveBookDone
mov r6 lineBuf
inc2 r6
call chargeClock
load16 r0 rootBestMove
skipneq r0 0
jmp mainLoop ; (no legal move: checkEnd has already ended the game)
call playMove
call startTurn
mov r0 NoSq
store8 selSq r0
call drawBoard
call drawState
mov r0 yourMoveStr
call setStatus
call checkEnd
jmp mainLoop

; the search's reports (see rootSearch)
label reportBook
mov r0 1
store8 bookUsed r0
mov r0 PanelX
mov r1 7
call outMoveTo
mov r0 bookStr
call outStr
jmp outFlush

; reportIteration(): depth D  score S  then the PV, as far as fits
label reportIteration
mov r0 PanelX
mov r1 7
call outMoveTo
mov r0 depthStr
call outStr
load8 r0 rootDepth
call outDec
mov r0 scoreStr
call outStr
load16 r0 rootBestScore
call outScore
mov r0 escClearEol
call outStr
mov r0 PanelX
mov r1 8
call outMoveTo
mov r4 pvTable
mov r3 7 ; moves shown
label reportIterationPv
load16 r0 r4
skipneq r0 0
jmp reportIterationDone
push16 r3
push16 r4
call outMove
mov r0 ' '
call outc
pop16 r4
pop16 r3
inc2 r4
dec r3
skipeq r3 0
jmp reportIterationPv
label reportIterationDone
mov r0 escClearEol
call outStr
jmp outFlush

label reportFinished
ret

; pollHook() - a key while the engine thinks makes it move now. Preserves r0-r4.
label pollHook
push16 r0
push16 r1
mov r0 SyscallIdTryReadByte
mov r1 FdStdin
syscall
mov r1 256
skipneq r0 r1
jmp pollHookDone
mov r0 stopFlag
mov r1 1
store8 r0 r1
label pollHookDone
pop16 r1
pop16 r0
ret

; outScore(r0=score, the side to move's point of view) - from white's point of view, in pawns (+1.25) or as
; a mate (M3, -M3: moves)
label outScore
load8 r1 stm
skipeq r1 0
jmp outScoreNegate
jmp outScoreWhite
label outScoreNegate
mov r1 0
sub r0 r1 r0
label outScoreWhite
mov r1 '+'
skiplts r0 0
jmp outScoreSign
mov r1 '-'
mov r2 0
sub r0 r2 r0
label outScoreSign
push16 r0
mov r0 r1
call outc
pop16 r0
mov r1 MateNear
skipgt r0 r1
jmp outScorePawns
; a mate: (Mate-score+1)/2 moves
mov r1 Mate
sub r0 r1 r0
inc r0
shr r0 r0 1
push16 r0
mov r0 'M'
call outc
pop16 r0
jmp outDec
label outScorePawns
push16 r0
div r0 r0 100
call outDec
mov r0 '.'
call outc
pop16 r0
mov r1 r0
div r1 r1 100
mul r1 r1 100
sub r0 r0 r1
skiplt r0 10
jmp outDec
push16 r0
mov r0 '0'
call outc
pop16 r0
jmp outDec

; ---- keys ----

; handleKey(r0=key)
label handleKey
skipeq r0 27
jmp handleKeyNotEsc
; an escape sequence: arrows are ESC [ A-D
call readKey
skipeq r0 '['
ret
call readKey
skipneq r0 'A'
jmp keyUp
skipneq r0 'B'
jmp keyDown
skipneq r0 'C'
jmp keyRight
skipneq r0 'D'
jmp keyLeft
ret
label handleKeyNotEsc
skipneq r0 13
jmp keyEnter
skipneq r0 10
jmp keyEnter
skipneq r0 32 ; space
jmp keyEnter
skipneq r0 127
jmp keyBackspace
skipneq r0 8
jmp keyBackspace
; a promotion letter after four typed characters
load8 r1 typeLen
skipeq r1 4
jmp handleKeyNotPromo
skipneq r0 'q'
jmp keyType
skipneq r0 'r'
jmp keyType
skipneq r0 'b'
jmp keyType
skipneq r0 'n'
jmp keyType
label handleKeyNotPromo
; a file letter or rank digit starts or continues a typed move
skiplt r0 'a'
jmp handleKeyLetter
skiplt r0 '1'
jmp handleKeyDigit
jmp handleKeyCommand
label handleKeyLetter
skipgt r0 'h'
jmp keyType
jmp handleKeyCommand
label handleKeyDigit
skipgt r0 '8'
jmp keyType
label handleKeyCommand
skipneq r0 'i'
jmp keyUp
skipneq r0 'k'
jmp keyDown
skipneq r0 'l'
jmp keyRight
skipneq r0 'j'
jmp keyLeft
skipneq r0 'q'
jmp quit
skipneq r0 'n'
jmp keyNew
skipneq r0 'u'
jmp keyTakeBack
skipneq r0 's'
jmp keySwitch
skipneq r0 '+'
jmp keyLevelUp
skipneq r0 '='
jmp keyLevelUp
skipneq r0 '-'
jmp keyLevelDown
ret

; cursor moves, as seen on the screen (the board may be drawn from black's side)
label keyUp
mov r1 16
jmp keyCursor
label keyDown
mov r1 240 ; -16
jmp keyCursor
label keyRight
mov r1 1
jmp keyCursor
label keyLeft
mov r1 255 ; -1
label keyCursor
load8 r0 playerSide
skipneq r0 0
jmp keyCursorGo
mov r0 256 ; black: the opposite way
sub r1 r0 r1
label keyCursorGo
load8 r0 curSq
add r2 r0 r1
and r2 r2 255
and r3 r2 136
skipeq r3 0
ret ; off the board
store8 curSq r2
call drawSq ; the old square
load8 r0 curSq
jmp drawSq

; Enter/space: play the typed move, or pick the cursor's square if it holds one of the player's pieces (again:
; unpick it), or move the picked piece there
label keyEnter
load8 r0 typeLen
skipeq r0 0
jmp keyEnterTyped
load8 r0 gameOver
skipeq r0 0
ret
load8 r0 curSq
mov r1 BoardBase
or r0 r0 r1
load8 r0 r0
mov r1 32 ; white piece bit
load8 r2 playerSide
skipeq r2 0
mov r1 16
and r0 r0 r1
skipneq r0 0
jmp keyEnterMove
; one of ours: pick it, or unpick it
load8 r0 selSq
load8 r1 curSq
skipneq r0 r1
jmp keyEnterUnpick
store8 selSq r1
skipneq r0 NoSq
jmp keyEnterDrawCur
call drawSq ; the previously picked square
label keyEnterDrawCur
load8 r0 curSq
jmp drawSq
label keyEnterUnpick
mov r1 NoSq
store8 selSq r1
jmp drawSq
; picked->cursor (a promotion as a queen)
label keyEnterMove
load8 r0 selSq
skipneq r0 NoSq
ret
mov r2 typeBuf
call sqToStr
load8 r0 curSq
call sqToStr
mov r0 'q'
store8 r2 r0
inc r2
mov r0 0
store8 r2 r0
mov r0 typeBuf
jmp tryMove

label keyEnterTyped
mov r0 typeBuf
load8 r1 typeLen
add r1 r0 r1
mov r2 0
store8 r1 r2
mov r1 0
store8 typeLen r1
load8 r1 gameOver
skipeq r1 0
jmp drawTyped
call tryMove
skipeq r0 0
ret
jmp drawTyped

; tryMove(r0=string) - if it's a legal move for the player, plays it and returns r0=1; else shows "Illegal
; move" and returns r0=0
label tryMove
load8 r1 stm
load8 r2 playerSide
skipeq r1 r2
jmp tryMoveBad
call moveFromStr
skipneq r0 0
jmp tryMoveBad
push16 r0
call legalMove
pop16 r1
skipneq r0 0
jmp tryMoveBad
push16 r1
call chargeClock
pop16 r0
call playMove
call startTurn
mov r0 NoSq
store8 selSq r0
call drawBoard
call drawState
call checkEnd
mov r0 1
ret
label tryMoveBad
mov r0 illegalStr
call setStatus
mov r0 0
ret

label keyBackspace
load8 r0 typeLen
skipneq r0 0
ret
dec r0
store8 typeLen r0
jmp drawTyped

label keyType
load8 r1 typeLen
skiplt r1 5
ret
mov r2 typeBuf
add r2 r2 r1
store8 r2 r0
inc r1
store8 typeLen r1
jmp drawTyped

label keyNew
call newGame
ret

; take back: back to the last position before this one with the player to move
label keyTakeBack
load8 r0 histFull
skipeq r0 0
jmp keyTakeBackNo
load8 r0 plyCount
load8 r1 playerSide
label keyTakeBackFind
skipneq r0 0
jmp keyTakeBackNo
dec r0
and r2 r0 1
skipeq r2 r1
jmp keyTakeBackFind
call replay
mov r0 NoSq
store8 selSq r0
jmp drawScreen
label keyTakeBackNo
mov r0 noTakeBackStr
jmp setStatus

; switch sides: the engine takes over the side to move
label keySwitch
load8 r0 playerSide
xor r0 r0 1
store8 playerSide r0
call startTurn
jmp drawScreen

label keyLevelUp
load8 r0 level
skipge r0 LevelMax
inc r0
store8 level r0
jmp drawState
label keyLevelDown
load8 r0 level
skiple r0 1
dec r0
store8 level r0
jmp drawState

; sqToStr(r0=square, r2=buf) - writes e.g. "e2" at r2, returns r2 advanced
label sqToStr
mov r1 r2
call moveToStrSq
mov r2 r1
ret

; ---- drawing ----

; drawScreen() - everything
label drawScreen
mov r0 escClearScreen
call outStr
mov r0 escHideCursor
call outStr
mov r0 PanelX
mov r1 1
call outMoveTo
mov r0 titleStr
call outStr
mov r2 11
mov r3 helpStr1
label drawScreenHelp
push16 r2
push16 r3
mov r0 PanelX
mov r1 r2
call outMoveTo
pop16 r0
push16 r0
call outStr
pop16 r3
pop16 r2
; next string: past the terminator
label drawScreenHelpNext
load8 r0 r3
inc r3
skipeq r0 0
jmp drawScreenHelpNext
inc r2
skipeq r2 16
jmp drawScreenHelp
call drawBoard
call drawState
load8 r0 gameOver
skipeq r0 0
jmp checkEnd ; (shows the result again)
mov r0 yourMoveStr
jmp setStatus

; drawBoard() - the squares and the rank and file labels
label drawBoard
mov r4 0 ; row on the screen
label drawBoardRank
mov r0 1
add r1 r4 BoardY
call outMoveTo
mov r0 '8'
sub r0 r0 r4
load8 r1 playerSide
skipeq r1 0
add r0 r4 '1'
call outc
inc r4
skipeq r4 8
jmp drawBoardRank
mov r0 BoardX
inc r0
mov r1 BoardY
add r1 r1 8
call outMoveTo
mov r4 0
label drawBoardFile
mov r0 'a'
add r0 r0 r4
load8 r1 playerSide
skipeq r1 0
jmp drawBoardFileBlack
jmp drawBoardFileOut
label drawBoardFileBlack
mov r0 'h'
sub r0 r0 r4
label drawBoardFileOut
call outc
mov r0 ' '
call outc
mov r0 ' '
call outc
inc r4
skipeq r4 8
jmp drawBoardFile
mov r4 0
label drawBoardSq
mov r0 r4
push16 r4
call drawSq
pop16 r4
inc r4
and r0 r4 8
skipneq r0 0
jmp drawBoardSq
add r4 r4 8 ; past the 0x88 hole to the next rank
skipge r4 128
jmp drawBoardSq
ret

; drawSq(r0=square) - one square: reverse video if dark, the piece, and the cursor's [ ] or the pick's < >
label drawSq
push16 r0
; screen column (file) and row (rank), from the player's side
and r2 r0 7
shr r3 r0 4
load8 r1 playerSide
skipeq r1 0
jmp drawSqBlack
mov r1 7
sub r3 r1 r3
jmp drawSqPos
label drawSqBlack
mov r1 7
sub r2 r1 r2
label drawSqPos
mul r0 r2 3
add r0 r0 BoardX
add r1 r3 BoardY
call outMoveTo
pop16 r0
push16 r0
; dark if file+rank is even
shr r1 r0 4
add r1 r1 r0
and r1 r1 1
skipeq r1 0
jmp drawSqLight
mov r0 escReverse
call outStr
label drawSqLight
pop16 r0
push16 r0
mov r1 ' '
load8 r2 curSq
load8 r3 selSq
skipneq r0 r3
mov r1 '<'
skipneq r0 r2
mov r1 '['
push16 r1
mov r0 r1
call outc
pop16 r1
pop16 r0
push16 r1
mov r1 BoardBase
or r0 r0 r1
load8 r0 r0
mov r1 ' '
skip6 r0
jmp drawSqPiece
jmp drawSqPieceOut
label drawSqPiece
and r0 r0 15
mov r1 pieceChars
add r1 r1 r0
load8 r1 r1
label drawSqPieceOut
mov r0 r1
call outc
pop16 r0
skipneq r0 '['
mov r0 ']'
skipneq r0 '<'
mov r0 '>'
call outc
mov r0 escNormal
jmp outStr

; drawState() - who plays what, the level, the clocks and the last move
label drawState
mov r0 PanelX
mov r1 3
call outMoveTo
mov r0 youWhiteStr
load8 r1 playerSide
skipeq r1 0
mov r0 youBlackStr
call outStr
mov r0 levelStr
call outStr
load8 r0 level
push16 r0
call outDec
pop16 r0
mul r0 r0 10
mov r1 levelDescs
add r0 r0 r1
sub r0 r0 10
call outStr
mov r0 PanelX
mov r1 4
call outMoveTo
mov r0 clockStr
call outStr
load16 r0 clockW
call outClock
mov r0 clockBlackStr
call outStr
load16 r0 clockB
call outClock
mov r0 escClearEol
call outStr
mov r0 PanelX
mov r1 9
call outMoveTo
mov r0 escClearEol
call outStr
load16 r0 lastMove
skipneq r0 0
jmp drawTyped
mov r0 lastStr
call outStr
load16 r0 lastMove
call outMove
; fall through
; drawTyped() - the move being typed
label drawTyped
mov r0 PanelX
mov r1 10
call outMoveTo
load8 r0 typeLen
skipneq r0 0
jmp drawTypedClear
mov r0 typedStr
call outStr
mov r4 0
label drawTypedLoop
load8 r1 typeLen
skiplt r4 r1
jmp drawTypedClear
mov r0 typeBuf
add r0 r0 r4
load8 r0 r0
push16 r4
call outc
pop16 r4
inc r4
jmp drawTypedLoop
label drawTypedClear
mov r0 escClearEol
jmp outStr

; setStatus(r0=string) - the status line
label setStatus
push16 r0
mov r0 PanelX
mov r1 6
call outMoveTo
pop16 r0
call outStr
mov r0 escClearEol
jmp outStr

; outClock(r0=seconds) - m:ss
label outClock
push16 r0
div r0 r0 60
call outDec
mov r0 ':'
call outc
pop16 r0
mov r1 r0
div r1 r1 60
mul r1 r1 60
sub r0 r0 r1
skiplt r0 10
jmp outDec
push16 r0
mov r0 '0'
call outc
pop16 r0
jmp outDec

; outMove(r0=move)
label outMove
mov r1 r6
inc6 r6
call moveToStr
mov r0 r6
dec6 r0
call outStr
dec6 r6
ret

; ---- output, queued in frontRam2 ----

; outc(r0=char) - clobbers r2, r3
label outc
load8 r2 outLen
mov r3 frontRam2
add r3 r3 r2
store8 r3 r0
inc r2
store8 outLen r2
skiplt r2 OutBufSize
jmp outFlush
ret

; outFlush() - writes the queued output. Preserves r0-r4.
label outFlush
push16 r0
push16 r1
push16 r2
push16 r3
push16 r4
load8 r4 outLen
mov r0 SyscallIdWrite
mov r1 FdStdout
mov r2 0
mov r3 frontRam2
syscall
mov r0 0
store8 outLen r0
pop16 r4
pop16 r3
pop16 r2
pop16 r1
pop16 r0
ret

; outStr(r0=string)
label outStr
load8 r1 r0
skipneq r1 0
ret
push16 r0
mov r0 r1
call outc
pop16 r0
inc r0
jmp outStr

; outDec(r0=n) - n in decimal
label outDec
skipge r0 10
jmp outDecDigit
push16 r0
div r0 r0 10
call outDec
pop16 r0
mov r1 r0
div r1 r1 10
mul r1 r1 10
sub r0 r0 r1
label outDecDigit
add r0 r0 '0'
jmp outc

; outMoveTo(r0=x, r1=y) - moves the terminal's cursor (0-based)
label outMoveTo
push16 r0
push16 r1
mov r0 27
call outc
mov r0 '['
call outc
pop16 r0
inc r0
call outDec
mov r0 ';'
call outc
pop16 r0
inc r0
call outDec
mov r0 'H'
jmp outc
