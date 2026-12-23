; files.s - rooks on open and half open files, and the bishop pair
;
; A rook on a file without pawns of its own side is worth more: rookFileOpen (no pawns at all) or rookFileSemi (enemy pawns
; only), a middle and an end game value (struct.s, from evalweights.json). It is counted as the rook comes and goes
; (rookOnOff), by the files with pawns as they were before the move; when a move changes those (few do), structUpdate has
; the rooks on the changed files corrected (rookFilesChanged).
; Having two or more bishops is worth PairMg/PairEg, counted when a bishop is captured or promoted to.

ab filesW 1 ; the files with white pawns (bit 0 = a)...
ab filesB 1 ; ...and black ones (together a word, white's the high byte; stateSave saves it)
ab newFilesW 1 ; structUpdate's
ab newFilesB 1

; part of pieceOnOff (make.s): r0=rook, r1=square pointer, r3=0 on, 1 off. Preserves r0-r4, r5=2 on return.
label rookOnOff
push16 r1
push16 r2
and r5 r1 7
mov r1 1
shl r1 r1 r5
load16 r2 filesW
call rookFileValue
skipneq r5 0
jmp rookOnOffDone
push16 r3
skip5 r0
xor r3 r3 1 ; black's count against white
load16 r1 r5
inc2 r5
load16 r2 r5
skipneq r3 0
jmp rookOnOffAdd
mov r5 0
sub r1 r5 r1
sub r2 r5 r2
label rookOnOffAdd
load16 r5 scoreMg
add r5 r5 r1
store16 scoreMg r5
load16 r5 scoreEg
add r5 r5 r2
store16 scoreEg r5
pop16 r3
label rookOnOffDone
pop16 r2
pop16 r1
mov r5 2
jmp pieceOnOffRookDone

; rookFileValue(r0=rook, r1=its file's bit, r2=filesW/filesB word) - returns r5=address of its file's two values, 0 for none.
; Preserves r0-r4.
label rookFileValue
skip5 r0
jmp rookFileValueBlack
shr r5 r2 8
and r5 r5 r1
skipeq r5 0
jmp rookFileValueNone
and r5 r2 r1
jmp rookFileValueEnemy
label rookFileValueBlack
and r5 r2 r1
skipeq r5 0
jmp rookFileValueNone
shr r5 r2 8
and r5 r5 r1
label rookFileValueEnemy
skipeq r5 0
jmp rookFileValueSemi
mov r5 rookFileOpen
ret
label rookFileValueSemi
mov r5 rookFileSemi
ret
label rookFileValueNone
mov r5 0
ret

; rookFilesChanged(r1=old filesW/filesB word, r2=new) - corrects the score for the rooks on the files that differ. Uses r0-r5.
label rookFilesChanged
store16 filesW r2
xor r0 r1 r2
shr r3 r0 8
or r3 r3 r0
and r3 r3 255 ; the changed files
mov r4 33088 ; the first one's square on rank 5 (BoardBase+64), as load8's offsets reach from -64 to 63
label rookFilesLoop
skip0 r3
jmp rookFilesNext
load8 r0 r4 -64
and r5 r0 7
skipneq r5 2
call rookFileCorrect
load8 r0 r4 -48
and r5 r0 7
skipneq r5 2
call rookFileCorrect
load8 r0 r4 -32
and r5 r0 7
skipneq r5 2
call rookFileCorrect
load8 r0 r4 -16
and r5 r0 7
skipneq r5 2
call rookFileCorrect
load8 r0 r4
and r5 r0 7
skipneq r5 2
call rookFileCorrect
load8 r0 r4 16
and r5 r0 7
skipneq r5 2
call rookFileCorrect
load8 r0 r4 32
and r5 r0 7
skipneq r5 2
call rookFileCorrect
load8 r0 r4 48
and r5 r0 7
skipneq r5 2
call rookFileCorrect
label rookFilesNext
inc r4
shr r3 r3 1
skipeq r3 0
jmp rookFilesLoop
ret
; (r0=rook, r1=old files, r2=new, r4=a square on its file) Preserves r1-r4.
label rookFileCorrect
push16 r1
push16 r2
push16 r3
push16 r4
and r5 r4 7
mov r4 r1
mov r1 1
shl r1 r1 r5
mov r3 0
call rookFileAdd ; the new value
mov r2 r4
mov r3 1
call rookFileAdd ; less the old
pop16 r4
pop16 r3
pop16 r2
pop16 r1
ret
; (r0=rook, r1=file bit, r2=files, r3=0 to add, 1 to subtract) Preserves r0, r1, r4.
label rookFileAdd
call rookFileValue
skipneq r5 0
ret
skip5 r0
xor r3 r3 1
push16 r1
load16 r1 r5
inc2 r5
load16 r2 r5
skipneq r3 0
jmp rookFileAddUp
mov r5 0
sub r1 r5 r1
sub r2 r5 r2
label rookFileAddUp
load16 r5 scoreMg
add r5 r5 r1
store16 scoreMg r5
load16 r5 scoreEg
add r5 r5 r2
store16 scoreEg r5
pop16 r1
ret

; bishopCount(r2=piece list) - returns r0=its bishops. Uses r2, r3, r5.
label bishopCount
mov r0 0
mov r5 BoardBase
label bishopCountLoop
load8step r3 r2 1 ; (the first is the king)
skipneq r3 255
ret
or r3 r3 r5
load8 r3 r3
and r3 r3 7
skipneq r3 1
inc r0
jmp bishopCountLoop

; pairGone(r4=bishop) - a bishop is being captured (it is still on the board and in its list): if it was one of two, the pair
; is gone. pairCome(r3=bishop) - one has been promoted to: if it makes two, a pair. Both preserve r1-r4.
label pairGone
push16 r1
push16 r2
push16 r3
mov r2 wList
mov r1 1
skip5 r4
mov r2 bList
skip5 r4
mov r1 0
jmp pairChange
label pairCome
push16 r1
push16 r2
push16 r3
mov r2 wList
mov r1 0
skip5 r3
mov r2 bList
skip5 r3
mov r1 1
label pairChange
call bishopCount
skipneq r0 2
call pairScore
pop16 r3
pop16 r2
pop16 r1
ret
; pairScore(r1=0 to add a pair to the score, 1 to subtract one) Uses r0, r5.
label pairScore
load16 r0 scoreMg
skipeq r1 0
jmp pairScoreSub
add r0 r0 PairMg
store16 scoreMg r0
load16 r0 scoreEg
mov r5 PairEg
add r0 r0 r5
store16 scoreEg r0
ret
label pairScoreSub
sub r0 r0 PairMg
store16 scoreMg r0
load16 r0 scoreEg
mov r5 PairEg
sub r0 r0 r5
store16 scoreEg r0
ret

; pairSetup() - counts both sides' pairs, for a new position
label pairSetup
mov r2 wList
call bishopCount
mov r1 0
skiplt r0 2
call pairScore
mov r2 bList
call bishopCount
mov r1 1
skiplt r0 2
call pairScore
ret
