; order.s - move ordering: killer moves for quiet moves (captures are picked by MVV-LVA in search.s)

const KillerPlies 16
aw killers 32 ; two killer moves (quiet moves that caused a beta cutoff) per ply, for plies below KillerPlies

; killersFirst() - (r4=frame) moves this ply's killer moves, if they are among the quiet moves just generated
; in [cursor,end), to the front of them, the first killer first
label killersFirst
load8 r0 ply
skiplt r0 KillerPlies
ret
shl r0 r0 2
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
skipneq r3 0
ret ; no killer
mov r2 r1
mov r5 r4
inc14 r5
load16 r5 r5 ; end
label killerToFrontLoop
skiplt r2 r5
ret ; not found
load16 r0 r2
skipneq r0 r3
jmp killerToFrontFound
inc2 r2
jmp killerToFrontLoop
label killerToFrontFound
load16 r0 r1
store16 r2 r0
store16 r1 r3
inc2 r1
ret
