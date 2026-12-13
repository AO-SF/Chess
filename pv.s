; pv.s - the principal variation: a triangular table of moves, row p holding the best line found from ply p
; (row 0 the root's, printed in the info lines). Row p has PvPlies-p entries, ended early by a 0 move.
;
; search clears its row on entry, and when a move raises alpha the row becomes that move followed by the
; child's row (pvUpdate). Plies from PvPlies on aren't tracked.

const PvPlies 8
ab followPv 1 ; the node being searched is on the previous iteration's PV (see search.s)
; (pvTable is in layout.s, after the board)
db pvRowTable 0,16,30,42,52,60,66,70,72 ; byte offset of each row

; pvClear(r0=ply) - empties the ply's row, if it is tracked. Uses r0, r5.
label pvClear
cmp r5 r0 PvPlies
skiplt r5
ret
mov r5 pvRowTable
add r0 r0 r5
load8 r0 r0
mov r5 pvTable
add r0 r0 r5
mov r5 0
store16 r0 r5
ret

; pvUpdate(r0=move) - the current ply's row becomes the move followed by the next ply's row. Uses r0-r5.
label pvUpdate
load8 r1 ply
cmp r2 r1 PvPlies
skiplt r2
ret
mov r2 pvRowTable
add r2 r2 r1
load8 r2 r2
mov r3 pvTable
add r2 r2 r3 ; this row
store16 r2 r0
mov r3 PvPlies
sub r3 r3 r1
dec r3 ; entries to copy: the next row's length
mov r4 r3
inc r4
shl r4 r4 1
add r4 r4 r2 ; the next row
label pvUpdateLoop
cmp r0 r3 r3
skipneqz r0
ret
inc2 r2
load16 r0 r4
store16 r2 r0
inc2 r4
dec r3
cmp r0 r0 r0
skipeqz r0
jmp pvUpdateLoop
ret
