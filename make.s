; make.s - making and taking back moves, keeping the evaluation terms and the hash key up to date
;
; The evaluation is incremental. scoreMg and scoreEg hold the sums over all pieces of their middle game and
; end game values (material and piece-square value together, from white's point of view), and phase holds
; the sum of the pieces' phase weights (24 with all the pieces on the board; see evaluate in search.s).
; makeMove updates them along with the hash key. Callers save and restore them, with the castling rights and
; en passant square, around makeMove/unmakeMove (stateSave/stateRestore), so unmakeMove doesn't undo them.
;
; evalTable (tables.s): for each piece type 1-6 a 512 byte block holding, for each colour c (0 white, 1 black)
; and 0x88 square, the pair of words [middle game][end game] at offset c*32+sq*4. Both colours fit in the
; one block because squares never use bit 3, so their 4 byte entries never use bit 5 of the offset, which
; is where black's go. Black's values are negated (white's point of view).

; pieceOn(r0=piece, r1=square pointer) - adds the piece's values on the square to scoreMg/scoreEg and toggles
; it in the hash key (unless hashOff): for a piece arriving on a square. Preserves r1-r4.
; pieceOff(r0=piece, r1=square pointer) - the opposite: for a piece leaving a square. Preserves r1-r4.
; (They share the code: r3 is 0 for on, 1 for off.)
label pieceOn
push16 r3
mov r3 0
jmp pieceOnOff
label pieceOff
push16 r3
mov r3 1
label pieceOnOff
push16 r2
; hash key ^= key(piece, square): an odd multiply and an xorshift of piece and square (distinct for each
; pair), computed rather than read from a table
mov r5 hashOff
load8 r5 r5
cmp r5 r5 r5
skipeqz r5
jmp pieceOnOffNoHash
mov r5 15
and r2 r0 r5
mov r5 8
shl r2 r2 r5
add r2 r2 r1
mov r5 40503
mul r2 r2 r5
mov r5 7
shr r5 r2 r5
xor r2 r2 r5
mov r5 hashKey
load16 r5 r5
xor r2 r2 r5
mov r5 hashKey
store16 r5 r2
label pieceOnOffNoHash
; pawns and kings also change the pawn and king structure (struct.s)
skip2 r0
jmp pieceOnOffEval ; B, R, Q
skip0 r0
jmp pieceOnOffStruct ; P, K (N has bit 0 set)
label pieceOnOffEval
; r0=address of the [mg][eg] entry in evalTable: evalTable+(type-1)*512+colour*32+sq*4
mov r5 8
and r2 r0 r5 ; colour*8
mov r5 7
and r0 r0 r5
mov r5 7
shl r0 r0 r5 ; type*128
add r0 r0 r2
add r0 r0 r1 ; +0x8100+sq
mov r5 2
shl r0 r0 r5 ; *4: type*512+colour*32+sq*4 (+0x20400, which wraps to 0x400)
mov r5 evalTable
add r0 r0 r5
mov r5 1536 ; type 1 is at the start of the table (512), and the wrapped 0x400 (1024)
sub r0 r0 r5
; add (or subtract) the values
cmp r5 r3 r3
skipeqz r5
jmp pieceOnOffSub
load16 r2 r0 ; mg
mov r5 scoreMg
load16 r5 r5
add r2 r2 r5
mov r5 scoreMg
store16 r5 r2
inc2 r0
load16 r2 r0 ; eg
mov r5 scoreEg
load16 r5 r5
add r2 r2 r5
mov r5 scoreEg
store16 r5 r2
pop16 r2
pop16 r3
ret
label pieceOnOffSub
load16 r2 r0 ; mg
mov r5 scoreMg
load16 r5 r5
sub r2 r5 r2
mov r5 scoreMg
store16 r5 r2
inc2 r0
load16 r2 r0 ; eg
mov r5 scoreEg
load16 r5 r5
sub r2 r5 r2
mov r5 scoreEg
store16 r5 r2
pop16 r2
pop16 r3
ret

; for pawns and kings: mark the structure as changed, and toggle a pawn's bit in pawnMasks
label pieceOnOffStruct
mov r5 structDirty
mov r2 1
store8 r5 r2
skip1 r0
call pawnToggle ; (pawn: bit 1 clear; king: set)
jmp pieceOnOffEval

; pawnToggle(r0=pawn, r1=square pointer) - toggles the pawn's bit in the pawn masks (pm0-pm15 in struct.s):
; byte colour*8+rank, bit file.
; Preserves r0-r4.
label pawnToggle
push16 r2
push16 r3
mov r2 r1
mov r5 4
shr r2 r2 r5
mov r5 7
and r2 r2 r5 ; rank
mov r5 8
and r5 r0 r5 ; colour*8
or r2 r2 r5
mov r5 pm0 ; pawnMasks (struct.s)
add r2 r2 r5
mov r5 7
and r5 r1 r5 ; file
mov r3 1
shl r3 r3 r5
load8 r5 r2
xor r5 r5 r3
store8 r2 r5
pop16 r3
pop16 r2
ret

; pawnToggleIf(r0=piece, r1=square pointer) - pawnToggle if the piece is a pawn. Preserves r0-r4.
label pawnToggleIf
mov r5 7
and r5 r0 r5
dec4 r5
cmp r5 r5 r5
skipneqz r5
jmp pawnToggle
ret

; phaseAdd(r0=piece) / phaseSub(r0=piece) - phase+=/-= the piece's phase weight. Only use r0 and r5.
label phaseAdd
mov r5 7
and r0 r0 r5
mov r5 phaseTable
add r0 r0 r5
load8 r0 r0
mov r5 phase
load8 r5 r5
add r0 r5 r0
mov r5 phase
store8 r5 r0
ret
label phaseSub
mov r5 7
and r0 r0 r5
mov r5 phaseTable
add r0 r0 r5
load8 r0 r0
mov r5 phase
load8 r5 r5
sub r0 r5 r0
mov r5 phase
store8 r5 r0
ret

aw hashKey 1
aw structMg 1 ; the pawn and king structure's score (struct.s), included in scoreMg/scoreEg
aw structEg 1
ab structDirty 1 ; set by pieceOn/pieceOff when a pawn or king comes or goes
ab hashOff 1 ; set while searching from qsearch nodes, whose children's keys are never used (see search.s)
const HashSide 23387 ; toggled when the side to move changes

; castleRookSquares(r0=king's to pointer) - returns r0=rook from pointer, r1=rook to pointer
label castleRookSquares
mov r1 r0
skip2 r0 ; g file (6) has bit 2 set, c file (2) not
jmp castleRookSquaresQueen
inc r0
dec r1
ret
label castleRookSquaresQueen
dec2 r0
inc r1
ret

; makeMove(r0=move) - makes the move, returns r0=undo information for unmakeMove: (index<<8)|captured byte,
; where index is the captured piece's old place in its list. Callers save and restore the state (stateSave).
;
; Every move: update the castling rights, move the piece's values and hash key from the from square to the
; to square, remove any captured piece, and move the piece on the board and in its list. Then the special
; moves: a double push sets the en passant square, en passant removes the pawn behind the to square,
; castling moves the rook, and a promotion swaps the pawn for the new piece. Finally flip the side to move.
aw mkUndo 1
label makeMove
mov r1 mkMove
store16 r1 r0
mov r1 structDirty
mov r5 0
store8 r1 r5
mov r5 119
and r1 r0 r5
mov r5 BoardBase
or r1 r1 r5 ; r1=to
mov r5 8
shr r2 r0 r5
mov r5 119
and r2 r2 r5
mov r5 BoardBase
or r2 r2 r5 ; r2=from
mov r5 mkTo
store16 r5 r1
load8 r3 r2 ; r3=piece
mov r5 mkPiece
store8 r5 r3
load8 r4 r1 ; r4=captured byte (Empty if none)
mov r5 mkUndo
store16 r5 r4
mov r5 epSq
mov r0 0
store16 r5 r0
; castling rights: a move from or to a king or rook home square loses the rights that need it there
mov r5 castle
load8 r0 r5
cmp r0 r0 r0
skipneqz r0
jmp makeMoveCastleDone
mov r5 castleMaskTable
add r0 r2 r5
mov r5 BoardBase
sub r0 r0 r5
load8 r0 r0
mov r5 castle
load8 r5 r5
and r0 r0 r5
mov r5 castle
store8 r5 r0
mov r5 castleMaskTable
add r0 r1 r5
mov r5 BoardBase
sub r0 r0 r5
load8 r0 r0
mov r5 castle
load8 r5 r5
and r0 r0 r5
mov r5 castle
store8 r5 r0
label makeMoveCastleDone
; the piece leaves from and arrives on to
mov r0 r3
push16 r1
mov r1 r2
call pieceOff
pop16 r1
mov r0 r3
call pieceOn
skip6 r4
jmp makeMoveCapture
label makeMoveCaptureDone
mov r0 Empty
store8 r2 r0
store8 r1 r3
mov r0 r2
mov r2 wList
skip5 r3
mov r2 bList
call listMoveSq
; special moves (bit 3 set): which kind?
mov r0 mkMove
load16 r0 r0
skip3 r0
jmp makeMoveFinish
mov r5 FlagKindMask
and r0 r0 r5
mov r5 FlagDouble
cmp r5 r0 r5
skipneq r5
jmp makeMoveDouble
mov r5 FlagEp
cmp r5 r0 r5
skipneq r5
jmp makeMoveEp
mov r5 FlagCastle
cmp r5 r0 r5
skipneq r5
jmp makeMoveCastle
; promotion: 0x0808 Q, 0x0888 R, 0x8808 B, 0x8888 N. Swap the pawn now on the to square for the new piece.
mov r3 3
mov r5 2184 ; 0x0888
cmp r5 r0 r5
skipneq r5
mov r3 2
mov r5 34824 ; 0x8808
cmp r5 r0 r5
skipneq r5
mov r3 1
mov r5 34952 ; 0x8888
cmp r5 r0 r5
skipneq r5
mov r3 5
mov r0 mkPiece
load8 r0 r0
mov r5 56
and r0 r0 r5
or r3 r3 r0 ; r3=new piece (the type with the pawn's colour bits)
mov r1 mkTo
load16 r1 r1
store8 r1 r3
mov r0 mkPiece
load8 r0 r0
call pieceOff
mov r0 r3
call pieceOn
mov r0 r3
call phaseAdd
jmp makeMoveFinish
label makeMoveDouble
; the square passed over: rank 3 is rank 4 with bit 4 flipped (rank 6 is rank 5 likewise)
mov r0 mkTo
load16 r0 r0
mov r1 16
xor r0 r0 r1
mov r1 epSq
store16 r1 r0
jmp makeMoveFinish
label makeMoveEp
; the captured pawn is behind the to square (below it for white, above it for black)
mov r1 mkTo
load16 r1 r1
mov r0 mkPiece
load8 r0 r0
skip5 r0
inc32 r1
dec16 r1
load8 r0 r1
call pieceOff
mov r0 r1
call listRemove
mov r1 8
shl r0 r0 r1
mov r1 Empty
or r0 r0 r1
mov r1 mkUndo
store16 r1 r0
mov r1 mkTo
load16 r1 r1
mov r0 mkPiece
load8 r0 r0
skip5 r0
inc32 r1
dec16 r1
mov r0 Empty
store8 r1 r0
jmp makeMoveFinish
label makeMoveCastle
; the king has moved: now the rook, on the board, in its list and in the score and key
mov r0 mkTo
load16 r0 r0
call castleRookSquares ; r0=rook from, r1=rook to
load8 r3 r0 ; rook
mov r2 r0
mov r0 r3
call pieceOn ; (on its to square, r1)
push16 r1
mov r1 r2
mov r0 r3
call pieceOff
pop16 r1
mov r0 Empty
store8 r2 r0
store8 r1 r3
mov r0 r2
mov r2 wList
skip5 r3
mov r2 bList
call listMoveSq
label makeMoveFinish
mov r0 stm
load8 r1 r0
mov r2 1
xor r1 r1 r2
store8 r0 r1
mov r0 hashKey
load16 r1 r0
mov r2 HashSide
xor r1 r1 r2
store16 r0 r1
; a pawn or king moved, or a pawn was captured or promoted: update the structure score
mov r0 structDirty
load8 r0 r0
cmp r0 r0 r0
skipeqz r0
call structUpdate
mov r0 mkUndo
load16 r0 r0
ret
; a capture: take the captured piece (r4, on the to square r1) out of the score, phase and its list, and
; record its list index in the undo information
label makeMoveCapture
mov r0 r4
call pieceOff
mov r0 r4
call phaseSub
push16 r1
push16 r2
push16 r3
push16 r4
mov r0 r1
call listRemove
pop16 r4
mov r1 8
shl r0 r0 r1
or r0 r0 r4
mov r1 mkUndo
store16 r1 r0
pop16 r3
pop16 r2
pop16 r1
jmp makeMoveCaptureDone

; unmakeMove(r0=move, r1=undo) - takes back a move made by makeMove (castle, epSq and score are restored by
; the caller)
label unmakeMove
mov r2 mkMove
store16 r2 r0
mov r2 mkUndo
store16 r2 r1
mov r2 stm
load8 r3 r2
mov r4 1
xor r3 r3 r4
store8 r2 r3
mov r5 119
and r1 r0 r5
mov r5 BoardBase
or r1 r1 r5 ; r1=to
mov r5 8
shr r2 r0 r5
mov r5 119
and r2 r2 r5
mov r5 BoardBase
or r2 r2 r5 ; r2=from
load8 r3 r1 ; r3=piece
push16 r0
mov r0 r3
call pawnToggleIf ; (not a promoted piece: it is no pawn)
pop16 r0
; promotion: back to a pawn
skip3 r0
jmp unmakeMoveNotPromo
mov r5 2048 ; 0x0800
and r5 r0 r5
cmp r5 r5 r5
skipneqz r5
jmp unmakeMoveNotPromo
mov r5 56
and r3 r3 r5
mov r5 4
or r3 r3 r5
label unmakeMoveNotPromo
store8 r2 r3
push16 r1
mov r0 r3
mov r1 r2
call pawnToggleIf
pop16 r1
mov r5 mkPiece
store8 r5 r3
push16 r1
mov r0 r1
mov r1 r2
mov r2 wList
skip5 r3
mov r2 bList
call listMoveSq
pop16 r1
; captured piece
mov r0 mkUndo
load16 r0 r0
store8 r1 r0
skip6 r0
call pawnToggleIf ; a captured pawn back (Empty has bit 6 set)
skip6 r0
jmp unmakeMoveCapture
label unmakeMoveCaptureDone
mov r0 mkMove
load16 r0 r0
skip3 r0
ret
mov r5 FlagKindMask
and r0 r0 r5
mov r5 FlagEp
cmp r5 r0 r5
skipneq r5
jmp unmakeMoveEp
mov r5 FlagCastle
cmp r5 r0 r5
skipeq r5
ret
; castling: rook back
mov r0 r1
call castleRookSquares
load8 r3 r1
store8 r0 r3
mov r2 Empty
store8 r1 r2
mov r2 r0
mov r0 r1
mov r1 r2
mov r2 wList
skip5 r3
mov r2 bList
jmp listMoveSq
label unmakeMoveEp
mov r0 r1
mov r1 mkPiece
load8 r1 r1
mov r2 BP
skip5 r1
mov r2 WP
skip5 r1
inc32 r0
dec16 r0
store8 r0 r2
push16 r0
mov r1 r0
mov r0 r2
call pawnToggle
pop16 r0
mov r1 mkUndo
load16 r1 r1
mov r2 8
shr r1 r1 r2
jmp listRestore
label unmakeMoveCapture
mov r2 8
shr r0 r0 r2
mov r2 r1
mov r1 r0
mov r0 r2
call listRestore
jmp unmakeMoveCaptureDone


; stateSave() - pushes what makeMove changes but unmakeMove doesn't restore, for stateRestore: 7 words, the
; castling rights and phase (adjacent bytes), epSq, scoreMg, scoreEg, hashKey, structMg and structEg. Preserves r0, r2-r4.
label stateSave
pop16 r5 ; return address
mov r1 castle
load16 r1 r1 ; castle and phase
push16 r1
mov r1 epSq
load16 r1 r1
push16 r1
mov r1 scoreMg
load16 r1 r1
push16 r1
mov r1 scoreEg
load16 r1 r1
push16 r1
mov r1 hashKey
load16 r1 r1
push16 r1
mov r1 structMg
load16 r1 r1
push16 r1
mov r1 structEg
load16 r1 r1
push16 r1
mov r7 r5

; stateRestore() - pops the state pushed by stateSave. Preserves r2-r4.
label stateRestore
pop16 r5 ; return address
pop16 r0
mov r1 structEg
store16 r1 r0
pop16 r0
mov r1 structMg
store16 r1 r0
pop16 r0
mov r1 hashKey
store16 r1 r0
pop16 r0
mov r1 scoreEg
store16 r1 r0
pop16 r0
mov r1 scoreMg
store16 r1 r0
pop16 r0
mov r1 epSq
store16 r1 r0
pop16 r0
mov r1 castle
store16 r1 r0
mov r7 r5
