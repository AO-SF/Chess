; notation.s - moves and squares as text (UCI long algebraic), and the board display ('d' command)

db pieceChars '?BRQPNK??brqpnk?',0
db boardStmStr 'side ',0
db boardCastleStr ' castle ',0
db boardEpStr ' ep ',0
db boardScoreStr ' mg ',0
db boardEgStr ' eg ',0
db boardPhaseStr ' phase ',0
db boardEvalStr ' eval ',0
db boardCheckStr ' check ',0
db boardKeyStr ' key ',0


; moveToStr(r0=move, r1=buf) - writes the move in UCI form (e.g. e2e4, e7e8q) and a terminator
label moveToStr
push16 r0
mov r2 8
shr r0 r0 r2
call moveToStrSq
pop16 r0
push16 r0
call moveToStrSq
pop16 r0
mov r2 2056 ; promotion?
and r3 r0 r2
cmp r3 r3 r2
skipeq r3
jmp moveToStrEnd
mov r2 34952
and r0 r0 r2
mov r3 'q'
mov r2 2184
cmp r2 r0 r2
skipneq r2
mov r3 'r'
mov r2 34824
cmp r2 r0 r2
skipneq r2
mov r3 'b'
mov r2 34952
cmp r2 r0 r2
skipneq r2
mov r3 'n'
store8 r1 r3
inc r1
label moveToStrEnd
mov r0 0
store8 r1 r0
ret
; moveToStrSq(r0=square in low byte (flags allowed), r1=buf) - writes e.g. "e2", returns r1 advanced
label moveToStrSq
mov r2 7
and r2 r0 r2
mov r3 'a'
add r2 r2 r3
store8 r1 r2
inc r1
mov r2 4
shr r2 r0 r2
mov r3 7
and r2 r2 r3
mov r3 '1'
add r2 r2 r3
store8 r1 r2
inc r1
ret

; printMove(r0=move)
label printMove
mov r1 r6
inc6 r6
call moveToStr
mov r0 r6
dec6 r0
call puts0
dec6 r6
ret

; moveFromStr(r0=str) - returns r0=the pseudo-legal move in the position matching the UCI move string, or 0
label moveFromStr
push16 r0
call strToSq
mov r1 8
shl r4 r0 r1
pop16 r0
push16 r4
inc2 r0
push16 r0
call strToSq
pop16 r1
pop16 r4
or r4 r4 r0 ; r4=from<<8|to, or has bit 15 set if either was bad
skip7 r0
jmp moveFromStrSqOk
mov r0 0
ret
label moveFromStrSqOk
mov r0 32768
and r0 r4 r0
cmp r0 r0 r0
skipeqz r0
jmp moveFromStrFail
; promotion letter -> flags
inc2 r1
load8 r1 r1
mov r3 0
mov r2 'q'
cmp r2 r1 r2
skipneq r2
mov r3 2056
mov r2 'r'
cmp r2 r1 r2
skipneq r2
mov r3 2184
mov r2 'b'
cmp r2 r1 r2
skipneq r2
mov r3 34824
mov r2 'n'
cmp r2 r1 r2
skipneq r2
mov r3 34952
mov r0 mfsTarget
store16 r0 r4
mov r0 mfsPromo
store16 r0 r3
; Generate every move (on the stack, above mfsBase) and look for one with the same from/to (ignoring the flag
; bits, which the string doesn't give) and, for a promotion, the same piece. The stack is put back after.
call sideInCheck
mov r1 inCheck
store8 r1 r0
mov r0 mfsBase
store16 r0 r6
call genCaps
call genQuiets
mov r0 mfsBase
load16 r1 r0
label moveFromStrScan
cmp r2 r1 r6
skiplt r2
jmp moveFromStrNotFound
load16 r2 r1
inc2 r1
mov r5 30583 ; 0x7777
and r3 r2 r5
mov r5 mfsTarget
load16 r5 r5
cmp r3 r3 r5
skipeq r3
jmp moveFromStrScan
mov r5 2056 ; promotion?
and r3 r2 r5
cmp r3 r3 r5
skipeq r3
jmp moveFromStrFound
mov r5 34952
and r3 r2 r5
mov r5 mfsPromo
load16 r5 r5
cmp r3 r3 r5
skipeq r3
jmp moveFromStrScan
label moveFromStrFound
mov r0 r2
mov r5 mfsBase
load16 r6 r5
ret
label moveFromStrNotFound
mov r5 mfsBase
load16 r6 r5
mov r0 0
ret

aw mfsTarget 1
aw mfsPromo 1
aw mfsBase 1

label moveFromStrFail
mov r0 0
ret

; strToSq(r0=str) - returns r0=0x88 square for e.g. "e2", or with bit 7 set if invalid
label strToSq
load8 r1 r0
mov r2 'a'
sub r1 r1 r2
mov r2 8
cmp r2 r1 r2
skiplt r2
jmp strToSqBad
inc r0
load8 r2 r0
mov r3 '1'
sub r2 r2 r3
mov r3 8
cmp r3 r2 r3
skiplt r3
jmp strToSqBad
mov r3 4
shl r2 r2 r3
or r0 r1 r2
ret
label strToSqBad
mov r0 128
ret

; boardPrint() - prints the board and state (debugging)
label boardPrint
mov r4 BoardBase
mov r0 112
add r4 r4 r0 ; a8
label boardPrintLoop
load8 r0 r4
mov r1 '.'
skip6 r0
jmp boardPrintPiece
jmp boardPrintChar
label boardPrintPiece
mov r1 15
and r0 r0 r1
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
mov r0 24
sub r4 r4 r0
mov r0 BoardBase
cmp r0 r4 r0
skiplt r0
jmp boardPrintLoop
mov r0 boardStmStr
call puts0
mov r0 stm
load8 r0 r0
call putdec
mov r0 boardCastleStr
call puts0
mov r0 castle
load8 r0 r0
call putdec
mov r0 boardEpStr
call puts0
mov r0 epSq
load16 r0 r0
mov r1 255
and r0 r0 r1
call putdec
mov r0 boardScoreStr
call puts0
mov r0 scoreMg
load16 r0 r0
call putdecsigned
mov r0 boardEgStr
call puts0
mov r0 scoreEg
load16 r0 r0
call putdecsigned
mov r0 boardPhaseStr
call puts0
mov r0 phase
load8 r0 r0
call putdec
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
mov r0 hashKey
load16 r0 r0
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
