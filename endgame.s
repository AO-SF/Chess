; endgame.s - the evaluation when one side has a bare king (nothing but its king), from evaluate (eval.s)
;
; The strong side (the other one) gets, by what it has:
; - pawns only: the K+P v K rules below for each pawn (egKpk), which replace the score: the best pawn's, plus
;   KpkExtra for each other pawn (more than losing one can gain). The mop-up made the king chase the bare king
;   and leave its pawns, and the fitted tables hardly reward a pawn's advance.
; - otherwise the mop-up: a bonus for the bare king being far from the centre (mopCentreTable) and for the
;   kings being close (mopDistTable).
; - and with a bishop and a knight, on top of the mop-up, a bonus for the bare king being near a corner of the
;   bishop's colour (kbnTable), the only corners where it can be mated.
; The bonuses are never negative, so losing a piece never gains anything.
;
; Squares are taken in the strong side's coordinates: xored with egFlip (0 if white is the strong side, 0x70 if
; black is), so that the strong side always plays up the board and the tables are white's. The tables are from
; tools/gentables.py.

const KpkRun 400 ; K+P v K: the bare king can't catch the pawn (rule of the square)
const KpkKey 300 ; our king is on a key square of the pawn (a win whoever is to move)
const KpkPlain 100 ; neither
const KpkRank 40 ; per rank of the pawn, in the first two cases
const KpkPlainRank 20 ; per rank of the pawn otherwise
const KpkNear 10 ; otherwise: per step our king is nearer than the bare king to the square two in front of the pawn
const KpkExtra 150 ; for each pawn besides the best one

ab egFlip 1 ; 0 when white is the strong side, 0x70 when black is
ab egBareToMove 1 ; 1 if the bare king's side is to move

; evaluateBare(r0=score from white's point of view, r1=egFlip, r2=the strong side's piece list) - jumped to from
; evaluate, which pushed r1 (restored here); preserves r1, r3 and r4. Ends at evaluateSide with r0 updated.
label evaluateBare
push16 r3
push16 r4
push16 r0 ; the score so far
store8 egFlip r1
; the bare king's side is to move if stm xor (black is strong) is 1
mov r4 0
skipeq r1 0
mov r4 1
load8 r3 stm
xor r3 r3 r4
store8 egBareToMove r3
; r3 = the strong king, r4 = the bare king (strong side's coordinates)
load8 r3 r2
xor r3 r3 r1
mov r4 bList
skipeq r1 0
mov r4 wList
load8 r4 r4
xor r4 r4 r1
; by what the strong side has: its phase weight (only its pieces count) and its piece count (r0)
load8 r1 phase
mov r0 r2
add r0 r0 17
load8 r0 r0
skipneq r1 0
jmp egPawns
skipeq r1 2
jmp egMop
skipeq r0 3
jmp egMop
; phase 2 with two pieces: a bishop and a knight if their types xor to 4 (B 1, N 5; B+B, N+N and R+P don't)
mov r5 r2
load8step r1 r5 1 ; the first piece's square
load8step r2 r5 1 ; the second's
mov r5 BoardBase
or r0 r1 r5
load8 r0 r0
or r5 r2 r5
load8 r5 r5
xor r5 r5 r0
and r5 r5 7
skipeq r5 4
jmp egMop
; the bishop: the first piece if its type is 1, else the second
and r0 r0 7
skipeq r0 1
mov r1 r2
; its colour (file+rank)&1 in the strong side's coordinates: 0 dark (a1 and h8), 1 light (kbnTable's other half);
; r0 = the corner bonus, then the mop-up's on top
load8 r0 egFlip
xor r1 r1 r0
mov r0 r1
shr r0 r0 4
add r0 r0 r1
and r0 r0 1
shl r0 r0 3
add r0 r0 r4
mov r5 kbnTable
add r0 r0 r5
load8 r0 r0
jmp egMopAdd

; the mop-up: the bare king's distance from the centre and the kings' closeness
label egMop
mov r0 0
label egMopAdd
mov r5 mopCentreTable
add r1 r4 r5
load8 r1 r1
add r0 r0 r1
sub r1 r4 r3
add r1 r1 119
mov r5 mopDistTable
add r1 r1 r5
load8 r1 r1
add r0 r0 r1
; twice the bonus, to outweigh the pieces' own values, which change with the bare king's zone (zone.s: the wins turned into
; repetitions), added to the score (white's point of view)
shl r0 r0 1
pop16 r1
load8 r2 egFlip
skipeq r2 0
jmp egMopBlack
add r0 r1 r0
jmp egDone
label egMopBlack
sub r0 r1 r0
jmp egDone

; pawns only: the best pawn's K+P v K score, plus KpkExtra for each other pawn (r0 = the piece count, r2 = list)
label egPawns
dec r0
push16 r0 ; the number of pawns
push16 r0 ; pawns left to score
mov r1 0
push16 r1 ; the best score so far
label egPawnsLoop
inc r2
push16 r2
load8 r2 r2
load8 r1 egFlip
xor r2 r2 r1
call egKpk
pop16 r2
pop16 r1
skipge r1 r0
mov r1 r0
pop16 r0
dec r0
push16 r0
push16 r1
skipeq r0 0
jmp egPawnsLoop
pop16 r0 ; the best
pop16 r1
pop16 r1 ; the number of pawns
dec r1
mul r1 r1 KpkExtra
add r0 r0 r1
jmp egReplace

; egKpk(r2=pawn, r3=our king, r4=the bare king, all in the strong side's coordinates) - returns r0=the K+P v K
; score from the strong side's point of view (never negative). Uses r1.
label egKpk
; The race: the pawn queens unaided if the bare king is outside its square, i.e. further from the promotion
; square than the pawn's steps to it (7-rank, 5 from the 2nd rank) plus 1 if the bare side is to move, and
; our own king isn't in front of the pawn
mov r0 r2
shr r0 r0 4
mov r1 7
sub r1 r1 r0
skiple r1 5
mov r1 5
load8 r0 egBareToMove
add r1 r1 r0
push16 r1
mov r0 r2
or r0 r0 112
mov r1 r4
call egCheb
pop16 r1
skipgt r0 r1
jmp egKpkKey
xor r0 r3 r2
and r0 r0 7
skipeq r0 0
jmp egKpkRun ; our king is on another file
skipgt r3 r2
jmp egKpkRun ; or behind the pawn
jmp egKpkKey
label egKpkRun
mov r0 r2
shr r0 r0 4
mul r0 r0 KpkRank
mov r5 KpkRun
add r0 r0 r5
ret

; Key squares: our king there wins whoever is to move. For a rook's pawn, the next file in, on the 7th or 8th
; rank; otherwise the adjacent files (or the pawn's), 2 or 3 ranks in front of the pawn, or 1 from the 5th rank
; on. Not if the bare side is to move and can take the pawn (next to it, and our king isn't).
label egKpkKey
load8 r0 egBareToMove
skipneq r0 0
jmp egKpkKeySq
mov r0 r2
mov r1 r4
call egCheb
skipeq r0 1
jmp egKpkKeySq
mov r0 r2
mov r1 r3
call egCheb
skipeq r0 1
jmp egKpkPlain ; the pawn hangs
label egKpkKeySq
mov r0 r2
and r0 r0 7
skipneq r0 0
jmp egKpkRookA
skipneq r0 7
jmp egKpkRookH
; |our king's file - the pawn's| <= 1
mov r1 r3
and r1 r1 7
sub r1 r1 r0
inc r1
skiple r1 2
jmp egKpkPlain
; our king's rank - the pawn's: 2 or 3, or 1 with the pawn on the 5th rank or further
mov r0 r2
shr r0 r0 4
mov r1 r3
shr r1 r1 4
sub r1 r1 r0
mov r5 r1
dec2 r5
skipgt r5 1
jmp egKpkWin
skipeq r1 1
jmp egKpkPlain
skipge r0 4
jmp egKpkPlain
jmp egKpkWin
label egKpkRookA
mov r0 1
jmp egKpkRook
label egKpkRookH
mov r0 6
label egKpkRook
mov r1 r3
and r1 r1 7
skipeq r1 r0
jmp egKpkPlain
mov r1 r3
shr r1 r1 4
skipge r1 6
jmp egKpkPlain
label egKpkWin
mov r0 r2
shr r0 r0 4
mul r0 r0 KpkRank
mov r5 KpkKey
add r0 r0 r5
ret

; Otherwise: a little for the pawn's rank, and for our king being nearer than the bare king to the square two in
; front of the pawn (or on the last rank), where the key squares are
label egKpkPlain
mov r0 r2
add r0 r0 32
mov r1 r2
or r1 r1 112
skiplt r0 128
mov r0 r1
push16 r0
mov r1 r4
call egCheb
mov r1 r0
pop16 r0
push16 r1
mov r1 r3
call egCheb
pop16 r1
sub r1 r1 r0
mul r1 r1 KpkNear
mov r0 r2
shr r0 r0 4
mul r0 r0 KpkPlainRank
add r0 r0 r1
add r0 r0 KpkPlain
ret

; r0 is the score, from the strong side's point of view: make it white's
label egReplace
pop16 r1 ; (the old score)
load8 r2 egFlip
skipneq r2 0
jmp egDone
mov r5 0
sub r0 r5 r0
jmp egDone
label egDone
pop16 r4
pop16 r3
pop16 r1
jmp evaluateSide

; egCheb(r0=square, r1=square) - returns r0=the king distance between them
label egCheb
sub r0 r0 r1
add r0 r0 119
mov r5 chebTable
add r0 r0 r5
load8 r0 r0
ret
