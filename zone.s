; zone.s - which piece-square tables each side's pieces use, by where the enemy king is
;
; evalTable (tables.s) has several sets of tables, for the enemy king being in different zones: on the king side (f-h),
; the queen side (a-c) or in the centre files on its first two ranks, or further up. So a piece near the enemy king is worth
; what the fit says it is there, at almost no cost: pieceOnOff (make.s) reads its side's table address from the variables
; below. They only change when the enemy king changes zone; then the side's pieces are counted again (zoneKingMoved).
; kingZoneTable (tables.s), by the king's square seen from the attacking side, holds the set times 3 (a set is 768 bytes).

aw zoneBaseW 1 ; for white's pieces (the black king's zone): the address of the set's tables, less 128 (types start at 1)
aw zoneBaseB 1 ; for black's

; zoneSetW() / zoneSetB() - sets the variable for white's/black's pieces from the enemy king's square (its list's first
; entry). Uses r0, r5.
label zoneSetW
load8 r0 bList
mov r5 kingZoneTable
add r0 r0 r5
load8 r0 r0
shl r0 r0 8
load16 r5 evalBase
add r0 r0 r5
store16 zoneBaseW r0
ret
label zoneSetB
load8 r0 wList
xor r0 r0 112
mov r5 kingZoneTable
add r0 r0 r5
load8 r0 r0
shl r0 r0 8
load16 r5 evalBase
add r0 r0 r5
store16 zoneBaseB r0
ret

; zoneKingMoved() - after makeMove has moved the king mkPiece: if that changes the enemy pieces' tables, corrects the score
; for all of them. Uses r0-r5.
label zoneKingMoved
load8 r0 mkPiece
skip5 r0
jmp zoneBlackKingMoved
load16 r2 zoneBaseB
call zoneSetB
load16 r1 zoneBaseB
skipneq r1 r2
ret
mov r0 bList
mov r3 112 ; (black's squares are turned round to white's side)
call zoneChange
load16 r0 scoreMg ; black's values count against white
sub r0 r0 r3
store16 scoreMg r0
load16 r0 scoreEg
sub r0 r0 r4
store16 scoreEg r0
ret
label zoneBlackKingMoved
load16 r2 zoneBaseW
call zoneSetW
load16 r1 zoneBaseW
skipneq r1 r2
ret
mov r0 wList
mov r3 0
call zoneChange
load16 r0 scoreMg
add r0 r0 r3
store16 scoreMg r0
load16 r0 scoreEg
add r0 r0 r4
store16 scoreEg r0
ret

; zoneChange(r0=piece list, r1=new table address less 128, r2=the old, r3=square xor) - returns r3, r4 = how much more the
; list's pieces are worth in the new tables, middle and end game. There is no spare RAM for variables of its own, so it
; borrows pickBest's pbCur and pbEnd, only used while picking a move.
label zoneChange
store16 pbCur r1
sub r2 r2 r1
store16 pbEnd r2 ; from a value to the old one
mov r2 r3
mov r3 0
mov r4 0
label zoneChangeLoop
load8 r1 r0 ; the piece's square (255 after the last)
skipneq r1 255
ret
mov r5 BoardBase
or r5 r5 r1
load8 r5 r5
and r5 r5 7 ; its type
shl r5 r5 7
xor r1 r1 r2
or r1 r1 r5
load16 r5 pbCur
add r1 r1 r5
load8 r5 r1
add r3 r3 r5
load8step r5 r1 8
add r4 r4 r5
load16 r5 pbEnd
add r1 r1 r5
load8 r5 r1
sub r4 r4 r5
load8step r5 r1 -8
sub r3 r3 r5
inc r0
jmp zoneChangeLoop
