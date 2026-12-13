; fen.s - FEN parsing

; fenParse(r0=str) - sets up the position, returns r0=pointer after the FEN (and any move counters).
; Doesn't validate: junk in, junk position out (but no crash).
label fenParse
push16 r0
call boardClear
pop16 r0
; Piece placement: r1 walks the board from a8, rank by rank downwards. Digits skip squares, '/' moves to the
; start of the next rank down, letters are looked up in pieceChars (whose index is the piece's type and
; colour bits) and stored with the colour bit (white 32 / black 16) added.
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
mov r3 65520 ; 0xFFF0: back to the a file...
and r1 r1 r3
dec16 r1 ; ...of the rank below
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
; castling: KQkq set bits 1/2/4/8, '-' (or anything else) sets nothing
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
; en passant square, e.g. e3 (stored as a pointer), or '-' (0)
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

