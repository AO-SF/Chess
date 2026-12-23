; boardprint.s - the board display, for the UCI front end's 'd' command (debugging)

db boardStmStr 'side ',0
db boardCastleStr ' castle ',0
db boardEpStr ' ep ',0
db boardScoreStr ' mg ',0
db boardEgStr ' eg ',0
db boardPhaseStr ' phase ',0
db boardEvalStr ' eval ',0
db boardCheckStr ' check ',0
db boardKeyStr ' key ',0
db boardStructStr ' struct ',0

; boardPrint() - prints the board and state (debugging)
label boardPrint
; (the tables for the queens there are now, as a search would choose)
call zoneQueens
call zonesChanged
mov r4 BoardBase
add r4 r4 112 ; a8
label boardPrintLoop
load8 r0 r4
mov r1 '.'
skip6 r0
jmp boardPrintPiece
jmp boardPrintChar
label boardPrintPiece
and r0 r0 15
mov r1 pieceChars
add r0 r0 r1
load8 r1 r0
label boardPrintChar
push16 r4
mov r0 r1
call putc0
mov r0 ' '
call putc0
pop16 r4
inc r4
skip3 r4
jmp boardPrintLoop
push16 r4
mov r0 '\n'
call putc0
pop16 r4
sub r4 r4 24
mov r0 BoardBase
skiplt r4 r0
jmp boardPrintLoop
mov r0 boardStmStr
call puts0
load8 r0 stm
call putdec
mov r0 boardCastleStr
call puts0
load8 r0 castle
call putdec
mov r0 boardEpStr
call puts0
load16 r0 epSq
mov r1 255
and r0 r0 r1
call putdec
mov r0 boardScoreStr
call puts0
load16 r0 scoreMg
call putdecsigned
mov r0 boardEgStr
call puts0
load16 r0 scoreEg
call putdecsigned
mov r0 boardPhaseStr
call puts0
load8 r0 phase
call putdec
mov r0 boardStructStr
call puts0
load16 r0 structMg
call putdecsigned
mov r0 32
call putc0
load16 r0 structEg
call putdecsigned
mov r0 boardEvalStr
call puts0
call evaluate
call putdecsigned
mov r0 boardCheckStr
call puts0
call sideInCheck
call putdec
mov r0 boardKeyStr
call puts0
load16 r0 hashKey
call putdec
mov r0 '\n'
call putc0
mov r0 wList
call boardPrintList
mov r0 bList
; fall through
; boardPrintList(r0=list) - prints the squares in a piece list (debugging)
label boardPrintList
mov r4 r0
label boardPrintListLoop
load8 r0 r4
skip7 r0
jmp boardPrintListSq
mov r0 '\n'
call putc0
ret
label boardPrintListSq
push16 r4
mov r1 r6
inc4 r6
call moveToStrSq
mov r0 0
store8 r1 r0
mov r0 r6
dec4 r0
call puts0
dec4 r6
mov r0 ' '
call putc0
pop16 r4
inc r4
jmp boardPrintListLoop
