; board.s - the board and piece lists: clearing, building from the board (after FEN parsing), list updates,
; check tests

; boardClear() - empties the board, padding and piece lists. The padding and 0x88 holes become 0 (off the
; board: no flag bits), the 64 squares Empty, and the lists empty (all 0xFF, counts 0).
label boardClear
mov r0 padLow
mov r1 186 ; padLow+board+padHigh
mov r2 0
label boardClearPadLoop
store8 r0 r2
inc r0
dec r1
cmp r3 r1 r1
skipeqz r3
jmp boardClearPadLoop
mov r0 BoardBase
mov r2 Empty
mov r1 BoardEnd
label boardClearSqLoop
skip3 r0
store8 r0 r2
inc r0
cmp r3 r0 r1
skipeq r3
jmp boardClearSqLoop
; lists
mov r0 wList
mov r1 255
mov r2 36 ; wList, wCount, bList, bCount
label boardClearListLoop
store8 r0 r1
inc r0
dec r2
cmp r3 r2 r2
skipeqz r3
jmp boardClearListLoop
mov r0 wCount
mov r1 0
store8 r0 r1
mov r0 bCount
store8 r0 r1
ret

; boardSetup() - builds the piece lists (kings first) and the score and hash key from the board, after FEN
; parsing has filled in the board bytes. Two passes over the board: the first adds just the kings (so a king
; is always index 0 of its list), the second everything else.
label boardSetup
mov r4 1 ; pass 1: kings, pass 0: others
label boardSetupPass
mov r0 BoardBase
label boardSetupLoop
load8 r1 r0
mov r2 48 ; white or black piece bit (holes and empty squares have neither)
and r2 r1 r2
cmp r2 r2 r2
skipneqz r2
jmp boardSetupNext
mov r2 7
and r2 r1 r2
mov r3 6
cmp r2 r2 r3 ; king?
mov r3 0
skipneq r2
mov r3 1
cmp r3 r3 r4
skipeq r3
jmp boardSetupNext
; append to its side's list: list[count++]=square, and the hole next to the square holds the index
mov r2 wList
skip5 r1
mov r2 bList
mov r3 r2
inc17 r3
load8 r5 r3 ; index
push16 r5
inc r5
store8 r3 r5
pop16 r5
add r2 r2 r5
store8 r2 r0
mov r2 r0
inc8 r2
store8 r2 r5
label boardSetupNext
inc r0
mov r1 BoardEnd
cmp r1 r0 r1
skipeq r1
jmp boardSetupLoop
cmp r1 r4 r4
skipneqz r1
jmp boardSetupScore
mov r4 0
jmp boardSetupPass
; evaluation terms and hash key from scratch: start from nothing (and the side to move in the key), then add
; each piece as if it arrived on its square
label boardSetupScore
mov r1 0
mov r0 scoreMg
store16 r0 r1
mov r0 scoreEg
store16 r0 r1
mov r0 structMg
store16 r0 r1
mov r0 structEg
store16 r0 r1
mov r0 pm0 ; pawn masks
mov r2 16
label boardSetupMasks
store8 r0 r1
inc r0
dec r2
cmp r3 r2 r2
skipeqz r3
jmp boardSetupMasks
mov r0 phase
store8 r0 r1
mov r0 stm
load8 r0 r0
mov r1 0
cmp r0 r0 r0
skipeqz r0
mov r1 HashSide
mov r0 hashKey
store16 r0 r1
mov r1 BoardBase
label boardSetupScoreLoop
load8 r2 r1
mov r0 48
and r0 r2 r0
cmp r0 r0 r0
skipneqz r0
jmp boardSetupScoreNext
mov r0 r2
call pieceOn
mov r0 r2
call phaseAdd
label boardSetupScoreNext
inc r1
mov r0 BoardEnd
cmp r0 r1 r0
skipeq r0
jmp boardSetupScoreLoop
jmp structUpdate ; adds the pawn and king structure (from structMg/structEg 0)

; listRemove(r0=square pointer) - removes the piece on the square from its side's list (the board byte must
; still hold it), returns r0=its old list index. The list's last entry moves into the gap (so the king,
; index 0, never moves, as it is never captured), and the moved piece's hole is updated with its new index.
label listRemove
load8 r1 r0
mov r2 wList
skip5 r1
mov r2 bList
mov r3 r2
inc17 r3
load8 r4 r3
dec r4
store8 r3 r4 ; count--, r4=last index
mov r1 r0
inc8 r1
load8 r1 r1 ; r1=index
add r3 r2 r4
load8 r5 r3 ; r5=last square
add r0 r2 r1
store8 r0 r5 ; list[index]=last square
mov r0 255
store8 r3 r0 ; list[last]=end marker
mov r0 BoardBase
or r0 r0 r5
inc8 r0
store8 r0 r1 ; hole of last square=index
mov r0 r1
ret

; listRestore(r0=square pointer, r1=index) - puts the piece on the square back into its side's list at index
; (undoing listRemove; the board byte must already hold it). The piece listRemove moved into the gap goes
; back to the end of the list, unless the removed piece was itself the last one.
label listRestore
load8 r2 r0
mov r3 wList
skip5 r2
mov r3 bList
mov r2 r3
inc17 r2
load8 r4 r2 ; r4=last=count
inc r4
store8 r2 r4
dec r4
cmp r2 r1 r4
skipneq r2
jmp listRestoreSame
add r2 r3 r1
load8 r5 r2 ; square moved into index when removed
add r2 r3 r4
store8 r2 r5
mov r2 BoardBase
or r2 r2 r5
inc8 r2
store8 r2 r4
label listRestoreSame
add r2 r3 r1
store8 r2 r0
mov r2 r0
inc8 r2
store8 r2 r1
ret

; listMoveSq(r0=from pointer, r1=to pointer, r2=list) - the list entry for the piece on from now says to
label listMoveSq
mov r3 r0
inc8 r3
load8 r3 r3
mov r4 r1
inc8 r4
store8 r4 r3
add r2 r2 r3
store8 r2 r1
ret

; sideInCheck() - returns r0=1 if the side to move's king is attacked
label sideInCheck
mov r0 stm
load8 r0 r0
cmp r0 r0 r0
skipeqz r0
jmp sideInCheckBlack
mov r0 wList
load8 r0 r0
mov r1 BoardBase
or r0 r0 r1
jmp attackedByB
label sideInCheckBlack
mov r0 bList
load8 r0 r0
mov r1 BoardBase
or r0 r0 r1
jmp attackedByW

; moverInCheck() - after makeMove: returns r0=1 if the side that moved left its king attacked (illegal)
label moverInCheck
mov r0 stm
load8 r0 r0
cmp r0 r0 r0
skipeqz r0
jmp moverInCheckWhite
mov r0 bList
load8 r0 r0
mov r1 BoardBase
or r0 r0 r1
jmp attackedByW
label moverInCheckWhite
mov r0 wList
load8 r0 r0
mov r1 BoardBase
or r0 r0 r1
jmp attackedByB

; genCaps()/genQuiets() - generate for the side to move (pushing moves onto the stack, see gen.s)
label genCaps
mov r0 stm
load8 r0 r0
cmp r0 r0 r0
skipeqz r0
jmp genCapsB
jmp genCapsW
label genQuiets
mov r0 stm
load8 r0 r0
cmp r0 r0 r0
skipeqz r0
jmp genQuietsB
jmp genQuietsW

