; board.s - position set up (FEN), piece lists, make/unmake, move strings. See chess.s for the conventions.

db pieceChars '?BRQPNK??brqpnk?',0
db boardStmStr 'side ',0
db boardCastleStr ' castle ',0
db boardEpStr ' ep ',0
db boardScoreStr ' score ',0
db boardCheckStr ' check ',0
db boardKeyStr ' key ',0

; boardClear() - empties the board, padding and piece lists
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

; fenParse(r0=str) - sets up the position, returns r0=pointer after the FEN (and any move counters)
label fenParse
push16 r0
call boardClear
pop16 r0
mov r1 BoardBase
mov r2 112
add r1 r1 r2 ; a8
label fenParseBoardLoop
load8 r2 r0
inc r0
mov r3 ' '
cmp r3 r2 r3
skipgt r3
jmp fenParseBoardDone ; space or end
mov r3 '/'
cmp r3 r2 r3
skipeq r3
jmp fenParseNotSlash
mov r3 65520 ; 0xFFF0
and r1 r1 r3
dec16 r1
jmp fenParseBoardLoop
label fenParseNotSlash
mov r3 '9'
cmp r3 r2 r3
skiplt r3
jmp fenParsePiece
mov r3 '0'
sub r2 r2 r3
add r1 r1 r2
jmp fenParseBoardLoop
label fenParsePiece
; find the character in pieceChars
mov r3 pieceChars
label fenParsePieceFind
load8 r4 r3
cmp r5 r4 r4
skipneqz r5
jmp fenParseBoardLoop ; unknown character, ignore
cmp r5 r4 r2
skipneq r5
jmp fenParsePieceFound
inc r3
jmp fenParsePieceFind
label fenParsePieceFound
mov r4 pieceChars
sub r3 r3 r4 ; index: white 1-6, black 9-14
mov r4 32
skip3 r3
jmp fenParsePieceWhite
mov r4 16
label fenParsePieceWhite
or r3 r3 r4
store8 r1 r3
inc r1
jmp fenParseBoardLoop
label fenParseBoardDone
dec r0
call skipSpaces
; side to move
load8 r2 r0
mov r1 0
mov r3 'b'
cmp r3 r2 r3
skipneq r3
mov r1 1
mov r3 stm
store8 r3 r1
cmp r3 r2 r2
skipeqz r3
inc r0
call skipSpaces
; castling
mov r1 0
label fenParseCastleLoop
load8 r2 r0
mov r3 ' '
cmp r3 r2 r3
skipgt r3
jmp fenParseCastleDone
inc r0
mov r3 'K'
cmp r3 r2 r3
skipneq r3
inc1 r1
mov r3 'Q'
cmp r3 r2 r3
skipneq r3
inc2 r1
mov r3 'k'
cmp r3 r2 r3
skipneq r3
inc4 r1
mov r3 'q'
cmp r3 r2 r3
skipneq r3
inc8 r1
jmp fenParseCastleLoop
label fenParseCastleDone
mov r3 castle
store8 r3 r1
call skipSpaces
; en passant square
mov r1 0
load8 r2 r0
mov r3 'a'
cmp r3 r2 r3
skipge r3
jmp fenParseEpDone
mov r3 'a'
sub r2 r2 r3
inc r0
load8 r3 r0
mov r4 '1'
sub r3 r3 r4
mov r4 4
shl r3 r3 r4
or r2 r2 r3
mov r1 BoardBase
or r1 r1 r2
label fenParseEpDone
mov r3 epSq
store16 r3 r1
; skip the rest of this word and up to two numbers (half move clock and move number)
label fenParseSkipEp
load8 r2 r0
mov r3 ' '
cmp r3 r2 r3
skipgt r3
jmp fenParseSkipEpDone
inc r0
jmp fenParseSkipEp
label fenParseSkipEpDone
call skipSpaces
call fenSkipNumber
call skipSpaces
call fenSkipNumber
push16 r0
call boardSetup
pop16 r0
ret

; fenSkipNumber(r0=str) - returns r0 past any digits
label fenSkipNumber
load8 r1 r0
mov r2 '0'
sub r1 r1 r2
mov r2 10
cmp r2 r1 r2
skiplt r2
ret
inc r0
jmp fenSkipNumber

; boardSetup() - builds the piece lists (kings first) and the score from the board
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
; add to list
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
; score and hash key
label boardSetupScore
mov r0 score
mov r1 0
store16 r0 r1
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
call hashToggle
mov r0 r2
call matGet
push16 r0
mov r0 r2
call pstGet
pop16 r3
add r0 r0 r3
mov r3 128
sub r0 r0 r3
mov r3 score
load16 r4 r3
add r4 r4 r0
store16 r3 r4
label boardSetupScoreNext
inc r1
mov r0 BoardEnd
cmp r0 r1 r0
skipeq r0
jmp boardSetupScoreLoop
ret

; pstGet(r0=piece, r1=square pointer) - returns r0=biased piece-square value. Only uses r0 and r5.
label pstGet
mov r5 15
and r0 r0 r5
mov r5 7
shl r0 r0 r5
add r0 r0 r1
mov r5 pstTable
add r0 r0 r5
mov r5 BoardBase
sub r0 r0 r5
load8 r0 r0
ret

; matGet(r0=piece) - returns r0=material value (white's point of view). Only uses r0 and r5.
label matGet
mov r5 15
and r0 r0 r5
add r0 r0 r0
mov r5 matTable
add r0 r0 r5
load16 r0 r0
ret

; scoreAdd(r0=value) - score+=value. Only uses r0 and r5.
label scoreAdd
mov r5 score
load16 r5 r5
add r0 r0 r5
mov r5 score
store16 r5 r0
ret

; hashToggle(r0=piece, r1=square pointer) - hashKey^=key(piece, square). The keys are computed (an odd multiply
; and an xorshift of piece and square, so distinct for each pair) rather than read from a table, as reading progmem
; is slow on the hardware. Only uses r0 and r5.
aw hashKey 1
const HashSide 23387 ; toggled when the side to move changes
label hashToggle
mov r5 15
and r0 r0 r5
mov r5 8
shl r0 r0 r5
add r0 r0 r1
mov r5 40503
mul r0 r0 r5
mov r5 7
shr r5 r0 r5
xor r0 r0 r5
mov r5 hashKey
load16 r5 r5
xor r0 r0 r5
mov r5 hashKey
store16 r5 r0
ret

; listRemove(r0=square pointer) - removes the piece on the square from its side's list (the board byte must
; still hold it), returns r0=its old list index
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
; (undoing listRemove; the board byte must already hold it)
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

; makeMove(r0=move) - makes the move, returns r0=undo information for unmakeMove: (index<<8)|captured byte.
; Callers save and restore castle, epSq and score themselves.
aw mkUndo 1
label makeMove
mov r1 mkMove
store16 r1 r0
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
mov r5 mkFrom
store16 r5 r2
load8 r3 r2 ; r3=piece
mov r5 mkPiece
store8 r5 r3
load8 r4 r1 ; r4=captured byte
mov r5 mkUndo
store16 r5 r4
mov r5 epSq
mov r0 0
store16 r5 r0
; castling rights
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
mov r0 r3
call hashToggle
push16 r1
mov r1 r2
mov r0 r3
call hashToggle
pop16 r1
; score+=pst(piece,to)-pst(piece,from)
mov r0 r3
call pstGet
push16 r0
mov r0 r3
push16 r1
mov r1 r2
call pstGet
pop16 r1
pop16 r5
sub r0 r5 r0
call scoreAdd
; capture?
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
; special moves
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
; promotion: 0x0808 Q, 0x0888 R, 0x8808 B, 0x8888 N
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
or r3 r3 r0 ; r3=new piece
mov r1 mkTo
load16 r1 r1
store8 r1 r3
mov r0 r3
call hashToggle
mov r0 mkPiece
load8 r0 r0
call hashToggle
; score+=mat(new)-mat(pawn)+pst(new,to)-pst(pawn,to)
mov r0 r3
call matGet
call scoreAdd
mov r0 r3
call pstGet
call scoreAdd
mov r0 mkPiece
load8 r3 r0
mov r0 r3
call matGet
mov r5 0
sub r0 r5 r0
call scoreAdd
mov r0 r3
call pstGet
mov r5 0
sub r0 r5 r0
call scoreAdd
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
; captured pawn is behind the to square
mov r0 mkTo
load16 r0 r0
mov r1 mkPiece
load8 r1 r1
skip5 r1
inc32 r0
dec16 r0
push16 r0
mov r1 r0
load8 r0 r0
push16 r0
call hashToggle
mov r0 r6
dec2 r0
load16 r0 r0
call matGet
mov r5 0
sub r0 r5 r0
call scoreAdd
pop16 r0
pop16 r1
push16 r1
call pstGet
mov r5 128
sub r0 r5 r0
call scoreAdd
pop16 r0
push16 r0
call listRemove
mov r1 8
shl r0 r0 r1
mov r1 Empty
or r0 r0 r1
mov r1 mkUndo
store16 r1 r0
pop16 r0
mov r1 Empty
store8 r0 r1
jmp makeMoveFinish
label makeMoveCastle
mov r0 mkTo
load16 r0 r0
call castleRookSquares
load8 r3 r0 ; rook
push16 r0
push16 r1
mov r1 r0
mov r0 r3
call hashToggle ; rook leaves its square
mov r1 r6
dec2 r1
load16 r1 r1
mov r0 r3
call hashToggle ; and arrives
pop16 r1
pop16 r0
store8 r1 r3
mov r2 Empty
store8 r0 r2
push16 r0
push16 r1
mov r2 wList
skip5 r3
mov r2 bList
call listMoveSq
pop16 r1
mov r0 r3
call pstGet
call scoreAdd
pop16 r1
mov r0 r3
call pstGet
mov r5 0
sub r0 r5 r0
call scoreAdd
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
mov r0 mkUndo
load16 r0 r0
ret
label makeMoveCapture
mov r0 r4
call hashToggle
; score-=mat(cap)+pst(cap,to)-128
mov r0 r4
call matGet
push16 r0
mov r0 r4
call pstGet
pop16 r5
add r0 r0 r5
mov r5 128
sub r0 r0 r5
mov r5 0
sub r0 r5 r0
call scoreAdd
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
; generate everything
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
mov r0 score
load16 r0 r0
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
