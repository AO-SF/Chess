; zone.s - which piece-square tables each side's pieces use, by where the kings are and whether the enemy has a queen
;
; evalTable (tables.s) has several sets of tables. Which one a side's pieces use depends on the zone of the enemy king, and of
; their own: on the king side (f-h), the queen side (a-c) or in the centre files on its first two ranks, or further up; and on
; whether the enemy had a queen when the search started. setMapTable gives the set for each combination (many share one). So a
; piece near a king is worth what the fit says it is there, at almost no cost: pieceOnOff (make.s) reads its side's table address
; from the variables below. They only change when a king changes zone; then the pieces are counted again (zoneKingMoved).
; (Following the queens during the search was no better: counting again whenever they are exchanged costs what it gains.)
; kingZoneTable (tables.s) gives a king's zone by its square, turned round for white's; setMapTable holds sets times 3 (a set is
; 768 bytes), by black king's zone*8+white king's zone*2+black has a queen for white's pieces, the other way round for black's.

aw zoneBaseW 1 ; for white's pieces: the address of the set's tables, less evalBase's offset (make.s)
aw zoneBaseB 1 ; for black's
ab zoneQueenW 1 ; white has a queen (zoneQueens)
ab zoneQueenB 1 ; black has

; zoneSets() - sets the variables from the kings' squares (their lists' first entries). Uses r0, r2, r3, r5.
label zoneSets
mov r5 kingZoneTable
load8 r0 bList
add r0 r0 r5
load8 r2 r0 ; the black king's zone
load8 r0 wList
xor r0 r0 112
add r0 r0 r5
load8 r3 r0 ; the white king's
shl r0 r2 2
or r0 r0 r3
shl r0 r0 1
load8 r5 zoneQueenB
or r0 r0 r5
mov r5 setMapTable
add r0 r0 r5
load8 r0 r0
shl r0 r0 8
load16 r5 evalBase
add r0 r0 r5
store16 zoneBaseW r0
shl r0 r3 2
or r0 r0 r2
shl r0 r0 1
load8 r5 zoneQueenW
or r0 r0 r5
mov r5 setMapTable
add r0 r0 r5
load8 r0 r0
shl r0 r0 8
load16 r5 evalBase
add r0 r0 r5
store16 zoneBaseB r0
ret

; zoneQueens() - notes which sides have a queen (then call zoneSets or zonesChanged). Uses r0-r2, r5.
label zoneQueens
mov r0 bList
call zoneHasQueen
store8 zoneQueenB r1
mov r0 wList
call zoneHasQueen
store8 zoneQueenW r1
ret
label zoneHasQueen ; r0=list, returns r1
mov r1 1
label zoneHasQueenLoop
load8 r2 r0
skipneq r2 255
jmp zoneHasQueenNone
mov r5 BoardBase
or r2 r2 r5
load8 r2 r2
and r2 r2 7
skipneq r2 3
ret
inc r0
jmp zoneHasQueenLoop
label zoneHasQueenNone
mov r1 0
ret

; zoneKingMoved() - after makeMove has moved the king mkPiece: if it changed zone, corrects the score for the pieces whose
; tables that changes. zonesChanged() - the same after any change. Use r0-r5.
label zoneKingMoved
load16 r0 mkMove
shr r1 r0 8
and r1 r1 119
and r0 r0 119
load8 r2 mkPiece
skip5 r2
jmp zoneKingMovedBlack
xor r0 r0 112
xor r1 r1 112
label zoneKingMovedBlack
mov r5 kingZoneTable
add r0 r0 r5
add r1 r1 r5
load8 r0 r0
load8 r1 r1
skipneq r0 r1
ret
label zonesChanged
load16 r0 zoneBaseB
push16 r0
load16 r0 zoneBaseW
push16 r0
call zoneSets
pop16 r2
load16 r1 zoneBaseW
skipneq r1 r2
jmp zonesChangedBlack
mov r0 wList
mov r3 0
call zoneChange
load16 r0 scoreMg
add r0 r0 r3
store16 scoreMg r0
load16 r0 scoreEg
add r0 r0 r4
store16 scoreEg r0
label zonesChangedBlack
pop16 r2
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

; zoneChange(r0=piece list, r1=new table address (as zoneBaseW), r2=the old, r3=square xor) - returns r3, r4 = how much more the
; list's pieces are worth in the new tables, middle and end game. Uses r0-r5.
aw zoneNew 1
aw zoneDiff 1
label zoneChange
store16 zoneNew r1
sub r2 r2 r1
store16 zoneDiff r2 ; from a value to the old one
mov r2 r3
mov r3 0
mov r4 0
label zoneChangeLoop
load8 r1 r0 ; the piece's square (255 after the last)
skipneq r1 255
ret
mov r5 BoardBase
or r1 r1 r5
load8 r5 r1
and r5 r5 7 ; its type
shl r5 r5 7
xor r1 r1 r2
add r1 r1 r5
load16 r5 zoneNew
add r1 r1 r5
load8 r5 r1
add r3 r3 r5
load8step r5 r1 8
add r4 r4 r5
load16 r5 zoneDiff
add r1 r1 r5
load8 r5 r1
sub r4 r4 r5
load8step r5 r1 -8
sub r3 r3 r5
inc r0
jmp zoneChangeLoop
