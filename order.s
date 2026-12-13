; order.s - move ordering: MVV-LVA picking of captures, and killer moves for quiet moves

aw pbCur 1
aw pbEnd 1
const KillerPlies 16
aw killers 32 ; two killer moves (quiet moves that caused a beta cutoff) per ply, for plies below KillerPlies

; pickBest(r0=cursor, r1=end) - swaps the best capture (MVV-LVA) in [cursor,end) to cursor
label pickBest
mov r5 pbEnd
store16 r5 r1
mov r5 pbCur
store16 r5 r0
mov r2 r0
mov r3 0
label pickBestLoop
load16 r4 r0
mov r5 119
and r1 r4 r5
mov r5 BoardBase
or r1 r1 r5
load8 r1 r1
mov r5 pieceRankTable
add r1 r1 r5
load8 r1 r1
mov r5 4
shl r1 r1 r5
mov r5 8
shr r4 r4 r5
mov r5 119
and r4 r4 r5
mov r5 BoardBase
or r4 r4 r5
load8 r4 r4
mov r5 pieceRankTable
add r4 r4 r5
load8 r4 r4
sub r1 r1 r4
cmp r5 r1 r3
skipgt r5
jmp pickBestNext
mov r3 r1
mov r2 r0
label pickBestNext
inc2 r0
mov r5 pbEnd
load16 r5 r5
cmp r5 r0 r5
skipge r5
jmp pickBestLoop
mov r5 pbCur
load16 r5 r5
load16 r0 r5
load16 r1 r2
store16 r5 r1
store16 r2 r0
ret

; killersFirst() - (r4=frame) moves this ply's killer moves, if they are among the quiet moves just generated
; in [cursor,end), to the front of them, the first killer first
label killersFirst
mov r0 ply
load8 r0 r0
mov r1 KillerPlies
cmp r1 r0 r1
skiplt r1
ret
mov r1 2
shl r0 r0 r1
mov r1 killers
add r0 r0 r1
push16 r0
load16 r3 r0
mov r1 r4
inc12 r1
load16 r1 r1 ; cursor
call killerToFront
pop16 r0
inc2 r0
load16 r3 r0
; fall through
; killerToFront(r1=position, r3=move, r4=frame) - if the move is in [position,end), swaps it with the move at
; position, and returns r1=position+2; else returns r1=position
label killerToFront
cmp r0 r3 r3
skipneqz r0
ret ; no killer
mov r2 r1
mov r5 r4
inc14 r5
load16 r5 r5 ; end
label killerToFrontLoop
cmp r0 r2 r5
skiplt r0
ret ; not found
load16 r0 r2
cmp r0 r0 r3
skipneq r0
jmp killerToFrontFound
inc2 r2
jmp killerToFrontLoop
label killerToFrontFound
load16 r0 r1
store16 r2 r0
store16 r1 r3
inc2 r1
ret
