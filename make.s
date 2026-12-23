; make.s - making and taking back moves, keeping the evaluation terms and the hash key up to date
;
; The evaluation is incremental. scoreMg and scoreEg hold the sums over all pieces of their middle game and
; end game values (material and piece-square value together, from white's point of view), and phase holds
; the sum of the pieces' phase weights (24 with all the pieces on the board; see evaluate in search.s).
; makeMove updates them along with the hash key. Callers save and restore them, with the castling rights and
; en passant square, around makeMove/unmakeMove (stateSave/stateRestore), so unmakeMove doesn't undo them.
;
; A piece's value is its type's base value (evalBaseTable, tables.s), counted by phaseAdd/phaseSub when a piece
; comes or goes (captures, promotions, setting up), plus its piece-square value, counted by pieceOn/pieceOff as
; it moves: evalTable holds for each piece type 1-6 a 128 byte block, by 0x88 square, of bytes above the base,
; the middle game's at sq and the end game's at sq+8 (in the 0x88 hole beside it), for white. Black's are
; white's on the mirrored square (sq^0x70), negated (white's point of view).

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
; hash key ^= key(piece, square): two rounds of an odd multiply and an xorshift of piece and square (distinct
; for each pair), computed rather than read from a table. (One round made the keys of mirrored white and black
; moves cancel out: after both sides castled, Re1 and Re8 gave the same key as before them.)
load8 r5 hashOff
skipeq r5 0
jmp pieceOnOffNoHash
and r2 r0 15
shl r2 r2 8
add r2 r2 r1
mov r5 40503
mul r2 r2 r5
shr r5 r2 7
xor r2 r2 r5
mov r5 40503
mul r2 r2 r5
shr r5 r2 9
xor r2 r2 r5
load16 r5 hashKey
xor r2 r2 r5
store16 hashKey r2
label pieceOnOffNoHash
; pawns and kings also change the pawn and king structure (struct.s)
skip2 r0
jmp pieceOnOffEval ; B, R, Q
skip0 r0
jmp pieceOnOffStruct ; P, K (N has bit 0 set)
label pieceOnOffEval
; r2=address of the middle game byte: the side's set of tables (see zone.s)+(type-1)*128+sq (black: the mirrored
; square, and the opposite sign)
mov r2 r1
and r5 r0 7
skipneq r5 2
jmp rookOnOff ; (and back: a rook's file, files.s)
label pieceOnOffRookDone
shl r5 r5 7
add r2 r2 r5
skip3 r0
jmp pieceOnOffWhite
xor r2 r2 112
xor r3 r3 1
load16 r5 zoneBaseB
jmp pieceOnOffValues
label pieceOnOffWhite
load16 r5 zoneBaseW
label pieceOnOffValues
add r2 r2 r5
; add (or subtract) the values
skipeq r3 0
jmp pieceOnOffSub
load8 r0 r2 ; mg
load16 r5 scoreMg
add r0 r0 r5
store16 scoreMg r0
load8step r0 r2 8 ; eg
load16 r5 scoreEg
add r0 r0 r5
store16 scoreEg r0
pop16 r2
pop16 r3
ret
label pieceOnOffSub
load8 r0 r2 ; mg
load16 r5 scoreMg
sub r0 r5 r0
store16 scoreMg r0
load8step r0 r2 8 ; eg
load16 r5 scoreEg
sub r0 r5 r0
store16 scoreEg r0
pop16 r2
pop16 r3
ret

; for pawns and kings: mark the structure as changed, and toggle a pawn's bit in pawnMasks
label pieceOnOffStruct
mov r2 1
store8 structDirty r2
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
shr r2 r2 4
and r2 r2 7; rank
and r5 r0 8; colour*8
or r2 r2 r5
mov r5 pm0 ; pawnMasks (struct.s)
add r2 r2 r5
and r5 r1 7; file
mov r3 1
shl r3 r3 r5
load8 r5 r2
xor r5 r5 r3
store8 r2 r5
pop16 r3
pop16 r2
ret

; pawnMoved(r1, r2=square pointers, r3=pawn) - toggles the pawn's bits for both squares. Preserves r1, r2.
label pawnMoved
and r4 r3 8
mov r5 pm0
add r4 r4 r5
shr r5 r2 4
and r5 r5 7
add r5 r5 r4
and r0 r2 7
mov r3 1
shl r3 r3 r0
load8 r0 r5
xor r0 r0 r3
store8 r5 r0
shr r5 r1 4
and r5 r5 7
add r5 r5 r4
and r0 r1 7
mov r3 1
shl r3 r3 r0
load8 r0 r5
xor r0 r0 r3
store8 r5 r0
ret

; pawnToggleIf(r0=piece, r1=square pointer) - pawnToggle if the piece is a pawn. Preserves r0-r4.
label pawnToggleIf
and r5 r0 7
dec4 r5
skipneq r5 0
jmp pawnToggle
ret

; phaseAdd(r0=piece) / phaseSub(r0=piece) - a piece comes / goes: phase+=/-= its phase weight, and the score
; +=/-= its base value (see the top; both tables are indexed by piece&15, black's base values negated).
; Preserves r1-r4.
label phaseAdd
push16 r2
and r0 r0 15
mov r5 phaseTable
add r5 r5 r0
load8 r5 r5
load8 r2 phase
add r2 r2 r5
store8 phase r2
shl r0 r0 2
mov r5 evalBaseTable
add r0 r0 r5
load16 r2 r0 ; mg
load16 r5 scoreMg
add r2 r5 r2
store16 scoreMg r2
inc2 r0
load16 r2 r0 ; eg
load16 r5 scoreEg
add r2 r5 r2
store16 scoreEg r2
pop16 r2
ret
label phaseSub
push16 r2
and r0 r0 15
mov r5 phaseTable
add r5 r5 r0
load8 r5 r5
load8 r2 phase
sub r2 r2 r5
store8 phase r2
shl r0 r0 2
mov r5 evalBaseTable
add r0 r0 r5
load16 r2 r0 ; mg
load16 r5 scoreMg
sub r2 r5 r2
store16 scoreMg r2
inc2 r0
load16 r2 r0 ; eg
load16 r5 scoreEg
sub r2 r5 r2
store16 scoreEg r2
pop16 r2
ret

aw hashKey 1
aw structMg 1 ; the pawn and king structure's score (struct.s), included in scoreMg/scoreEg
aw structEg 1
ab structDirty 1 ; set by pieceOn/pieceOff when a pawn or king comes or goes
aw evalBase 1 ; evalTable-128-BoardBase (so that square pointers can be added), set at startup: the base for zoneSets (no label arithmetic)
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
ab mkUndoHigh 1 ; (the word mkUndo, big endian)
ab mkUndoLow 1
label makeMove
store16 mkMove r0
mov r1 structDirty
mov r5 0
store8 r1 r5
and r1 r0 119
mov r5 BoardBase
or r1 r1 r5 ; r1=to
shr r2 r0 8
and r2 r2 119
mov r5 BoardBase
or r2 r2 r5 ; r2=from
store16 mkTo r1
load8 r3 r2 ; r3=piece
store8 mkPiece r3
load8 r4 r1 ; r4=captured byte (Empty if none)
store16 mkUndoHigh r4
mov r5 epSq
mov r0 0
store16 r5 r0
; castling rights: a move from or to a king or rook home square loses the rights that need it there
load8 r0 castle
skipneq r0 0
jmp makeMoveCastleDone
mov r5 castleMaskTable
add r0 r2 r5
mov r5 BoardBase
sub r0 r0 r5
load8 r0 r0
load8 r5 castle
and r0 r0 r5
store8 castle r0
mov r5 castleMaskTable
add r0 r1 r5
mov r5 BoardBase
sub r0 r0 r5
load8 r0 r0
load8 r5 castle
and r0 r0 r5
store8 castle r0
label makeMoveCastleDone
; the piece leaves from and arrives on to: as pieceOff and pieceOn, but together. First the hash key
load8 r5 hashOff
skipeq r5 0
jmp makeMoveNoHash
and r0 r3 15
shl r0 r0 8
mov r5 40503
add r3 r0 r1
mul r3 r3 r5
shr r4 r3 7
xor r3 r3 r4
mul r3 r3 r5
shr r4 r3 9
xor r3 r3 r4
add r0 r0 r2
mul r0 r0 r5
shr r4 r0 7
xor r0 r0 r4
mul r0 r0 r5
shr r4 r0 9
xor r0 r0 r4
xor r0 r0 r3
load16 r4 hashKey
xor r0 r0 r4
store16 hashKey r0
load8 r3 mkPiece
label makeMoveNoHash
; what else changes, by type: B, Q, N nothing; R its file; P, K the structure
and r5 r3 7
skip2 r3
jmp makeMoveSlider
skip0 r3
jmp makeMoveStructPiece
; the values: the to square's less the from square's
label makeMoveValues ; r5=type
shl r5 r5 7
skip5 r3
jmp makeMoveValuesBlack
load16 r0 zoneBaseW
add r5 r5 r0
add r4 r1 r5
add r3 r2 r5
load8 r5 r4
load8 r0 r3
sub r5 r5 r0
load16 r0 scoreMg
add r0 r0 r5
store16 scoreMg r0
load8step r5 r4 8
load8step r0 r3 8
sub r5 r5 r0
load16 r0 scoreEg
add r0 r0 r5
store16 scoreEg r0
jmp makeMoveValuesDone
label makeMoveValuesBlack
load16 r0 zoneBaseB
add r5 r5 r0
xor r4 r1 112
add r4 r4 r5
xor r3 r2 112
add r3 r3 r5
load8 r5 r3
load8 r0 r4
sub r5 r5 r0
load16 r0 scoreMg
add r0 r0 r5
store16 scoreMg r0
load8step r5 r3 8
load8step r0 r4 8
sub r5 r5 r0
load16 r0 scoreEg
add r0 r0 r5
store16 scoreEg r0
label makeMoveValuesDone
load8 r3 mkPiece
load16 r4 mkUndoHigh
skip6 r4
jmp makeMoveCapture
label makeMoveCaptureDone
mov r0 Empty
store8 r2 r0
store8 r1 r3
; and in its list
load8 r5 r2 8 ; index
mov r0 r1
inc8 r0
store8 r0 r5
mov r0 wList
skip5 r3
mov r0 bList
add r0 r0 r5
store8 r0 r1
; special moves (bit 3 set): which kind?
load16 r0 mkMove
skip3 r0
jmp makeMoveFinish
mov r5 FlagKindMask
and r0 r0 r5
skipneq r0 FlagDouble
jmp makeMoveDouble
skipneq r0 FlagEp
jmp makeMoveEp
mov r5 FlagCastle
skipneq r0 r5
jmp makeMoveCastle
; promotion: 0x0808 Q, 0x0888 R, 0x8808 B, 0x8888 N. Swap the pawn now on the to square for the new piece.
mov r3 3
mov r5 2184 ; 0x0888
skipneq r0 r5
mov r3 2
mov r5 34824 ; 0x8808
skipneq r0 r5
mov r3 1
mov r5 34952 ; 0x8888
skipneq r0 r5
mov r3 5
load8 r0 mkPiece
and r0 r0 56
or r3 r3 r0 ; r3=new piece (the type with the pawn's colour bits)
load16 r1 mkTo
store8 r1 r3
load8 r0 mkPiece
call pieceOff
load8 r0 mkPiece
call phaseSub
mov r0 r3
call pieceOn
mov r0 r3
call phaseAdd
and r0 r3 7
skipneq r0 1
call pairCome
jmp makeMoveFinish
label makeMoveSlider
skipeq r5 2
jmp makeMoveValues
; a rook: its file's value, if it changes file (files.s)
xor r0 r1 r2
and r0 r0 7
skipneq r0 0
jmp makeMoveValues
push16 r1
push16 r2
mov r0 r3
and r5 r2 7
mov r3 1
push16 r1
shl r1 r3 r5
load16 r2 filesW
call rookFileAdd ; (r3=1: off)
pop16 r1
and r5 r1 7
mov r3 1
shl r1 r3 r5
load16 r2 filesW
mov r3 0
call rookFileAdd
pop16 r2
pop16 r1
load8 r3 mkPiece
mov r5 2
jmp makeMoveValues
label makeMoveStructPiece
mov r0 1
store8 structDirty r0
skip1 r3
call pawnMoved ; (pawn: bit 1 clear; king: set)
load8 r3 mkPiece
and r5 r3 7
jmp makeMoveValues
label makeMoveDouble
; the square passed over: rank 3 is rank 4 with bit 4 flipped (rank 6 is rank 5 likewise)
load16 r0 mkTo
xor r0 r0 16
store16 epSq r0
jmp makeMoveFinish
label makeMoveEp
; the captured pawn is behind the to square (below it for white, above it for black)
load16 r1 mkTo
load8 r0 mkPiece
skip5 r0
inc32 r1
load8step r0 r1 -16
call pieceOff
load8 r0 r1
call phaseSub
mov r0 r1
call listRemove
shl r0 r0 8
or r0 r0 Empty
store16 mkUndoHigh r0
load16 r1 mkTo
load8 r0 mkPiece
skip5 r0
inc32 r1
dec16 r1
mov r0 Empty
store8 r1 r0
jmp makeMoveFinish
label makeMoveCastle
; the king has moved: now the rook, on the board, in its list and in the score and key
load16 r0 mkTo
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
xor r1 r1 1
store8 r0 r1
mov r0 hashKey
load16 r1 r0
mov r2 HashSide
xor r1 r1 r2
store16 r0 r1
; a pawn or king moved, or a pawn was captured or promoted: update the structure score
load8 r0 structDirty
skipeq r0 0
call makeMoveStruct
load16 r0 mkUndoHigh
ret
label makeMoveStruct
load8 r0 mkPiece
and r0 r0 7
skipeq r0 6
jmp structUpdate
; the king moved: only its own terms change, unless it took a pawn
load8 r0 mkUndoLow
and r0 r0 7
skipeq r0 4
jmp makeMoveStructKing
call structUpdate
jmp zoneKingMoved
label makeMoveStructKing
call structKingMoved
jmp zoneKingMoved ; and the pieces may use other tables now
; a capture: take the captured piece (r4, on the to square r1) out of the score, phase and its list, and
; record its list index in the undo information
label makeMoveCapture
push16 r2
; as pieceOff and phaseSub, together: the hash key...
load8 r5 hashOff
skipeq r5 0
jmp makeMoveCaptureNoHash
and r0 r4 15
shl r0 r0 8
add r0 r0 r1
mov r5 40503
mul r0 r0 r5
shr r3 r0 7
xor r0 r0 r3
mul r0 r0 r5
shr r3 r0 9
xor r0 r0 r3
load16 r3 hashKey
xor r0 r0 r3
store16 hashKey r0
label makeMoveCaptureNoHash
; ...what else changes by type, the phase...
and r3 r4 7
skipneq r3 4
call pawnGone
skipneq r3 2
call rookGone
skipneq r3 1
call pairGone
and r5 r4 15
mov r0 phaseTable
add r0 r0 r5
load8 r0 r0
load8 r2 phase
sub r2 r2 r0
store8 phase r2
; ...and its values: the type's base ones and those of its square
shl r5 r5 2
mov r0 evalBaseTable
add r5 r5 r0
shl r3 r3 7
skip5 r4
jmp makeMoveCaptureBlack
load16 r0 zoneBaseW
add r3 r3 r0
add r3 r3 r1
load16 r0 r5
load8 r2 r3
add r2 r2 r0
load16 r0 scoreMg
sub r0 r0 r2
store16 scoreMg r0
inc2 r5
load16 r0 r5
load8step r2 r3 8
add r2 r2 r0
load16 r0 scoreEg
sub r0 r0 r2
store16 scoreEg r0
jmp makeMoveCaptureList
label makeMoveCaptureBlack
load16 r0 zoneBaseB
add r3 r3 r0
xor r0 r1 112
add r3 r3 r0
load16 r0 r5
load8 r2 r3
sub r2 r2 r0
load16 r0 scoreMg
add r0 r0 r2
store16 scoreMg r0
inc2 r5
load16 r0 r5
load8step r2 r3 8
sub r2 r2 r0
load16 r0 scoreEg
add r0 r0 r2
store16 scoreEg r0
label makeMoveCaptureList
mov r0 r1
call listRemove
shl r0 r0 8
load16 r1 mkTo
load8 r4 r1
or r0 r0 r4
store16 mkUndoHigh r0
pop16 r2
load8 r3 mkPiece
jmp makeMoveCaptureDone

; pawnGone(r1=square pointer, r4=pawn), rookGone(r1, r4=rook) - parts of a capture. They preserve r1, r3 and r4.
label pawnGone
mov r0 1
store8 structDirty r0
mov r0 r4
jmp pawnToggle
label rookGone
push16 r1
mov r0 r4
and r5 r1 7
mov r3 1
shl r1 r3 r5
load16 r2 filesW
call rookFileAdd ; (r3=1: off)
pop16 r1
mov r3 2
ret

; unmakeMove(r0=move, r1=undo) - takes back a move made by makeMove (castle, epSq and score are restored by
; the caller)
label unmakeMove
skip3 r0
jmp unmakePlain
store16 mkMove r0
store16 mkUndoHigh r1
mov r2 stm
load8 r3 r2
mov r4 1
xor r3 r3 r4
store8 r2 r3
and r1 r0 119
mov r5 BoardBase
or r1 r1 r5 ; r1=to
shr r2 r0 8
and r2 r2 119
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
skipneq r5 0
jmp unmakeMoveNotPromo
and r3 r3 56
or r3 r3 4
label unmakeMoveNotPromo
store8 r2 r3
push16 r1
mov r0 r3
mov r1 r2
call pawnToggleIf
pop16 r1
store8 mkPiece r3
push16 r1
mov r0 r1
mov r1 r2
mov r2 wList
skip5 r3
mov r2 bList
call listMoveSq
pop16 r1
; captured piece
load16 r0 mkUndoHigh
store8 r1 r0
skip6 r0
call pawnToggleIf ; a captured pawn back (Empty has bit 6 set)
skip6 r0
jmp unmakeMoveCapture
label unmakeMoveCaptureDone
; the king back: so are the enemy pieces' tables
load8 r0 mkPiece
and r0 r0 7
skipneq r0 6
call unmakeMoveZone
load16 r0 mkMove
skip3 r0
ret
mov r5 FlagKindMask
and r0 r0 r5
skipneq r0 FlagEp
jmp unmakeMoveEp
mov r5 FlagCastle
skipeq r0 r5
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
; the usual case, no special move
label unmakePlain
push16 r1 ; undo
load8 r3 stm
xor r3 r3 1
store8 stm r3
mov r5 BoardBase
and r1 r0 119
or r1 r1 r5 ; r1=to
shr r2 r0 8
and r2 r2 119
or r2 r2 r5 ; r2=from
load8 r3 r1 ; r3=piece
store8 r2 r3
load8 r5 r1 8 ; its list entry
mov r0 r2
inc8 r0
store8 r0 r5
mov r0 wList
skip5 r3
mov r0 bList
add r0 r0 r5
store8 r0 r2
and r0 r3 7
skipneq r0 6
jmp unmakePlainKing
skipneq r0 4
call pawnMoved
label unmakePlainCaptured
pop16 r0
store8 r1 r0
skip6 r0
jmp unmakePlainCapture
ret
label unmakePlainKing ; (its zone: see zoneKingMoved)
and r0 r1 119
and r2 r2 119
skip5 r3
jmp unmakePlainKingBlack
xor r0 r0 112
xor r2 r2 112
label unmakePlainKingBlack
mov r5 kingZoneTable
add r0 r0 r5
add r2 r2 r5
load8 r0 r0
load8 r2 r2
skipeq r0 r2
call zoneSets
jmp unmakePlainCaptured
label unmakePlainCapture
and r5 r0 7
skipneq r5 4
call pawnToggle ; a captured pawn back
shr r2 r0 8
mov r0 r1
mov r1 r2
jmp listRestore

label unmakeMoveZone
push16 r2
push16 r3
call zoneSets
pop16 r3
pop16 r2
ret
label unmakeMoveEp
mov r0 r1
load8 r1 mkPiece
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
load16 r1 mkUndoHigh
shr r1 r1 8
jmp listRestore
label unmakeMoveCapture
shr r0 r0 8
mov r2 r1
mov r1 r0
mov r0 r2
call listRestore
jmp unmakeMoveCaptureDone


; stateSave() - pushes what makeMove changes but unmakeMove doesn't restore, for stateRestore: 8 words, the
; castling rights and phase (adjacent bytes), epSq, scoreMg, scoreEg, hashKey, structMg, structEg and filesW/filesB. Preserves r0, r2-r4.
label stateSave
pop16 r5 ; return address
load16 r1 castle; castle and phase
push16 r1
load16 r1 epSq
push16 r1
load16 r1 scoreMg
push16 r1
load16 r1 scoreEg
push16 r1
load16 r1 hashKey
push16 r1
load16 r1 structMg
push16 r1
load16 r1 structEg
push16 r1
load16 r1 filesW
push16 r1
mov r7 r5

; stateRestore() - pops the state pushed by stateSave. Preserves r2-r4.
label stateRestore
pop16 r5 ; return address
pop16 r0
store16 filesW r0
pop16 r0
store16 structEg r0
pop16 r0
store16 structMg r0
pop16 r0
store16 hashKey r0
pop16 r0
store16 scoreEg r0
pop16 r0
store16 scoreMg r0
pop16 r0
store16 epSq r0
pop16 r0
store16 castle r0
mov r7 r5
