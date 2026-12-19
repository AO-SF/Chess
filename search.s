; search.s - alpha-beta (fail-soft negamax) with quiescence, for one node and its subtree (root.s runs it)
;
; Each search/qsearch call has a frame on the stack (fp points at it), followed by its move list (generated
; onto the stack), then per move the saved state while the child is searched:
;   frame: [old fp] [alpha] [beta] [depth] [best] [legal] [cursor] [end] [stage] [in check] [hash key] [eval]
;          [PV move]
;   per move: [move] [state: castle and phase, epSq, scoreMg, scoreEg, hash key, structMg, structEg] [undo]
;   ([child score])
; Repetitions: a node whose key matches the position 2, 4... plies earlier (found through the frames, then in
; histKeys for positions before the root) scores 0.
; Stage 0 = captures (picked best first by MVV-LVA), 1 = quiet moves (killers first, then in generated
; order), 2 = quiescence captures (no quiet stage follows), 3 = searching a null move (so the child doesn't
; try another), 4 = the previous iteration's PV move, first (see pv.s).
; PV move ordering: while followPv is set, the nodes being searched are on the previous iteration's
; principal variation (pvTable row 0, still intact while the first root move is searched). Such a node
; searches that move first (stage 4) and skips it later, and searching any other move clears followPv.
;
; Pruning and reductions (when not in check): reverse futility and null move pruning before the moves,
; futility pruning of quiet moves at depth 1, late move reductions, and delta pruning in qsearch. PVS:
; moves after the first get a null window first.

const Inf 32000
const NegInf 33536 ; -32000
const Mate 30000
const NegMate 35536 ; -30000
const MateNear 29800 ; scores beyond this are mates
const MaxPly 40
const FAlpha 2
const FrameSize 26
aw fp 1
ab ply 1
ab stopFlag 1
ab tickCount 1
aw ramMax 1 ; highest stack pointer seen in the search
aw ramLimit 1 ; 0x8000+RamLimit-RamListMax
const NullMinPhase 3 ; no null move with less material than this (phase weights), where zugzwang is likely
const RfpMargin 150 ; reverse futility margin per ply of depth
const FutilityMargin 250 ; depth 1: skip quiet moves when eval+this can't reach alpha
const DeltaPerRank 100 ; qsearch: a victim's rough value per pieceRankTable rank (P 1, N/B 3, R 5, Q 9)
const DeltaMargin 50

; qsearch(r0=alpha, r1=beta) - returns r0=score: captures only, with the static evaluation as a lower bound
; ("stand pat"). It builds the same frame as search, with stage 2 (captures only), then shares search's move
; loop. At the horizon (the first qsearch ply, below a full-width node) it tests for check, and in check
; with no legal move returns mate, so that a mate in 1 at the horizon is seen (standing pat misses it).
; Otherwise it stands pat even in check, as before. Deeper qsearch nodes don't test, and searching the
; evasions full width instead cost far more than it found (-84 +/- 40 Elo at 120+1, with the test at every node).
label qsearch
load16 r4 fp
skipneq r4 0
jmp qsearchHorizon ; a root move's child
mov r5 r4
inc16 r5
load16 r5 r5 ; the parent's stage
skipneq r5 2
jmp qsearchNotInCheck ; the parent is a qsearch node
label qsearchHorizon
push16 r0
push16 r1
call sideInCheck
mov r3 r0
pop16 r1
pop16 r0
skipeq r3 0
jmp qsearchInCheck
label qsearchNotInCheck
call nodeTick
push16 r0
call evaluate
mov r2 r0
pop16 r0
skiplts r2 r1
jmp qsearchStandPat ; eval>=beta
skiples r2 r0
mov r0 r2 ; alpha=max(alpha, eval)
; when even winning a queen (plus some) can't reach alpha, don't generate the captures
mov r3 1000
add r3 r2 r3
skipgts r3 r0
jmp qsearchStandPat
load8 r5 ply
skiplt r5 MaxPly
jmp qsearchStandPat
load16 r3 ramLimit
skiplt r6 r3
jmp qsearchStandPat ; out of RAM
; frame (legal starts at 1 so that no captures returns the stand pat score rather than a mate/stalemate)
mov r5 fp
load16 r4 r5
mov r3 r6
store16 r5 r3
push16 r4
push16 r0
push16 r1
mov r3 0
push16 r3 ; depth
push16 r2 ; best=eval
mov r3 1
push16 r3 ; legal
mov r3 0
push16 r3 ; cursor
push16 r3 ; end
mov r3 2
push16 r3 ; stage
mov r3 1
push16 r3 ; in check: not known (qsearch doesn't test), so 1 for moverInCheckFast
load16 r3 hashKey
push16 r3 ; hash key
push16 r2 ; eval
mov r3 0
push16 r3 ; PV move: none
load16 r4 fp
mov r5 r4
inc12 r5
store16 r5 r6
call genCaps
load16 r4 fp
inc14 r4
store16 r4 r6
jmp searchNext
label qsearchStandPat
mov r0 r2
ret
label qsearchInCheck
load16 r3 ramLimit
skiplt r6 r3
jmp qsearchNotInCheck ; (no room for the move list: don't test)
push16 r0
push16 r1
call hasLegalMove
mov r3 r0
pop16 r1
pop16 r0
skipeq r3 0
jmp qsearchNotInCheck ; not mate: stand pat as usual
load8 r0 ply
mov r1 NegMate
add r0 r1 r0 ; mated: -Mate+ply
ret

; hasLegalMove() - returns r0=1 if the side to move (in check: no castling) has a legal move, else 0. Generates
; the moves above the stack and tries them until one is legal. There is no spare RAM for variables of its own, so it
; borrows three that are unused at this point: pickBest's pbCur and pbEnd hold the cursor and the list's end, and
; genRet (only needed while moves are being generated) holds the list's start. Clobbers r0-r5.
label hasLegalMove
mov r0 1
store8 inCheck r0
store16 pbCur r6 ; the list's start
call genCaps
call genQuiets
store16 pbEnd r6
load16 r0 pbCur
store16 genRet r0
label hasLegalMoveLoop
load16 r2 pbCur
load16 r1 pbEnd
skiplt r2 r1
jmp hasLegalMoveNone
load16 r4 r2
inc2 r2
store16 pbCur r2
push16 r4 ; move (its slot then takes the result)
call stateSave
mov r0 r4
call makeMove
push16 r0 ; undo
call moverInCheck
mov r3 r0 ; 1: illegal
pop16 r1 ; undo
mov r2 r6
dec16 r2 ; the move's slot, under the 7 saved words
load16 r0 r2
store16 r2 r3
call unmakeMove
call stateRestore
pop16 r3 ; illegal?
skipeq r3 0
jmp hasLegalMoveLoop
mov r0 1
jmp hasLegalMoveDone
label hasLegalMoveNone
mov r0 0
label hasLegalMoveDone
load16 r6 genRet
ret

; search(r0=alpha, r1=beta, r2=depth) - returns r0=score (fail soft)
;
; Depth 0 goes to qsearch. Otherwise: push the frame, return 0 for a repetition (no check extension: it
; cost more than it found at the board's depths), then loop over the moves in stages (captures best first, then quiet moves). For each move: make it, skip it
; if it left our king attacked, search the child with the window negated, take it back, and update
; best/alpha, returning at once on a beta cutoff. With no legal moves it's mate (-Mate+ply) or stalemate (0).
label search
push16 r0
load8 r0 ply
call pvClear
pop16 r0
cmps r3 r2 0
skipgt r3
jmp searchLeaf
load16 r3 ramLimit
cmp r3 r6 r3
skiplt r3
jmp searchLeaf ; out of RAM for more full-width plies
call nodeTick
mov r5 fp
load16 r4 r5
mov r3 r6
store16 r5 r3
push16 r4 ; old fp
push16 r0 ; alpha
push16 r1 ; beta
push16 r2 ; depth
mov r3 NegInf
push16 r3 ; best
mov r3 0
push16 r3 ; legal
push16 r3 ; cursor
push16 r3 ; end
push16 r3 ; stage
call sideInCheck
push16 r0 ; in check
load16 r1 hashKey
push16 r1 ; hash key
; a repeated position is a draw
load16 r4 fp
load16 r4 r4 ; the parent's frame
push16 r0
call repetition
cmp r1 r0 r0
pop16 r0
skipeqz r1
jmp searchReturnZero
call evaluate
push16 r0 ; eval
; on the previous iteration's PV: this node's move from it (0 when the line ends, which ends following it)
load8 r3 followPv
skipneq r3 0
jmp searchPvPush ; (r3=0)
load8 r3 ply
skiplt r3 PvPlies
jmp searchPvEnd
shl r3 r3 1
mov r5 pvTable
add r3 r3 r5
load16 r3 r3 ; pvTable row 0, entry ply
skipeq r3 0
jmp searchPvPush
label searchPvEnd
mov r3 0
store8 followPv r3
label searchPvPush
push16 r3 ; PV move (0 for none)
; Pruning, when not in check (r0=eval, r4=frame):
load16 r4 fp
mov r5 r4
inc18 r5
load16 r1 r5 ; in check
skipeq r1 0
jmp searchGen
mov r5 r4
inc4 r5
load16 r1 r5 ; beta
mov r3 MateNear
skiplts r1 r3
jmp searchGen ; no pruning near mate scores
inc2 r5
load16 r2 r5 ; depth
; reverse futility (static null move): at depth 1-3, if eval-RfpMargin*depth>=beta, assume a cutoff
skiples r2 3
jmp searchNull
mov r3 RfpMargin
mul r3 r3 r2
sub r3 r0 r3
skipges r3 r1
jmp searchNull
mov r0 r3
jmp searchReturn
; null move: at depth>=2, if eval>=beta, let the opponent move twice; if that still fails high (searched
; R=2 plies shallower, 3 from depth 7), cut off. Not after another null move (the parent's stage is 3), nor
; with too little material.
label searchNull
mov r3 r4
inc24 r3
load16 r3 r3
skipeq r3 0
jmp searchGen ; not at a PV node (the null move's search would follow the PV)
skipges r2 2
jmp searchGen
skipges r0 r1
jmp searchGen
load8 r3 phase
mov r5 NullMinPhase
skipge r3 r5
jmp searchGen
load16 r3 r4 ; parent's frame
skipneq r3 0
jmp searchNullOk ; (the root has no frame)
inc16 r3
load16 r3 r3
mov r5 3
skipneq r3 r5
jmp searchGen
label searchNullOk
mov r5 r4
inc16 r5
mov r3 3
store16 r5 r3 ; our stage=3 while the null move is searched
call stateSave
mov r0 epSq
mov r3 0
store16 r0 r3
mov r0 stm
load8 r3 r0
xor r3 r3 1
store8 r0 r3
mov r0 hashKey
load16 r3 r0
mov r5 HashSide
xor r3 r3 r5
store16 r0 r3
mov r0 ply
load8 r3 r0
inc r3
store8 r0 r3
; child: search(-beta, -beta+1, depth-1-R) (beta and depth from the frame: stateSave clobbered r1)
mov r5 r4
inc4 r5
load16 r1 r5 ; beta
inc2 r5
load16 r2 r5 ; depth
mov r0 0
sub r0 r0 r1 ; -beta
mov r1 r0
inc r1
dec3 r2
skiplts r2 4 ; R=3 when depth-3>=4
dec r2
call search
mov r3 0
sub r3 r3 r0 ; null move score
mov r0 ply
load8 r1 r0
dec r1
store8 r0 r1
mov r0 stm
load8 r1 r0
xor r1 r1 1
store8 r0 r1
call stateRestore ; (keeps r3)
load16 r4 fp
mov r5 r4
inc16 r5
mov r0 0
store16 r5 r0 ; stage 0 again
load8 r0 stopFlag
skipeq r0 0
jmp searchReturnZero
mov r5 r4
inc4 r5
load16 r1 r5 ; beta
skipges r3 r1
jmp searchGen
mov r0 r3 ; fail high (don't return an unproven mate score)
mov r5 MateNear
skiplts r0 r5
mov r0 r1
jmp searchReturn
label searchGen
load16 r4 fp
; a PV node searches its PV move first, as a one move list (stage 4)
mov r5 r4
inc24 r5
load16 r0 r5
skipneq r0 0
jmp searchGenCaps
mov r5 r4
inc16 r5
mov r1 4
store16 r5 r1 ; stage 4
mov r5 r4
inc12 r5
store16 r5 r6 ; cursor
push16 r0
inc2 r5
store16 r5 r6 ; end
jmp searchNext
label searchGenCaps
mov r5 r4
inc12 r5
store16 r5 r6
call genCaps
load16 r4 fp
inc14 r4
store16 r4 r6
; The move loop: take the next move from [cursor,end) (for captures, first swapping the best remaining one to
; the cursor), and when the stage's moves run out, go to searchStageEnd.
label searchNext
load16 r4 fp
mov r5 r4
inc12 r5
load16 r0 r5 ; cursor
inc2 r5
load16 r1 r5 ; end
skiplt r0 r1
jmp searchStageEnd
inc2 r5
load16 r2 r5 ; stage
skipeq r2 1
call pickBest
label searchTake
load16 r4 fp
mov r5 r4
inc12 r5
load16 r1 r5
load16 r0 r1
inc2 r1
store16 r5 r1
; at a PV node, after the PV move: skip it, and the rest of the search isn't on the PV any more
mov r5 r4
inc24 r5
load16 r1 r5 ; PV move
skipneq r1 0
jmp searchTakeNotPv
mov r5 r4
inc16 r5
load16 r2 r5 ; stage
skipneq r2 4
jmp searchTakeNotPv
mov r2 0
store8 followPv r2
skipneq r0 r1
jmp searchNext ; searched already
label searchTakeNotPv
; Delta pruning in qsearch: if even winning the victim (plus DeltaMargin) can't lift the eval to alpha, skip
; the move, and the rest too, as they come in MVV order (but not promotions, which gain more)
mov r5 r4
inc16 r5
load16 r2 r5 ; stage
mov r3 2
skipeq r2 r3
jmp searchTakeMove
mov r2 FlagPromo
and r2 r0 r2
mov r3 FlagPromo
skipneq r2 r3
jmp searchTakeMove
and r2 r0 119
mov r3 BoardBase
or r2 r2 r3
load8 r2 r2 ; victim (Empty for en passant: counts as a pawn)
mov r3 pieceRankTable
add r2 r2 r3
load8 r2 r2
mul r2 r2 DeltaPerRank
add r2 r2 DeltaMargin
mov r5 r4
inc22 r5
load16 r3 r5 ; eval
add r2 r2 r3
mov r5 r4
inc2 r5
load16 r3 r5 ; alpha
skipgts r2 r3
jmp searchStageEnd ; eval+victim+margin<=alpha
; Bad captures in qsearch: skip a capture by a piece worth more than its victim when a pawn of the victim's side
; guards the square (a cheap stand-in for SEE)
and r2 r0 119
mov r3 BoardBase
or r2 r2 r3 ; victim square
load8 r3 r2
mov r5 pieceRankTable
add r3 r3 r5
load8 r3 r3 ; victim rank
shr r1 r0 8
and r1 r1 119
mov r5 BoardBase
or r1 r1 r5
load8 r1 r1
mov r5 pieceRankTable
add r1 r1 r5
load8 r1 r1 ; attacker rank
skipgt r1 r3
jmp searchTakeMove
; the victim's pawns that could guard it: black ones at +15/+17 with white to move, white ones at -17/-15
add r1 r2 15
mov r3 BP
load8 r5 stm
skipeq r5 0
sub r1 r2 17
skipeq r5 0
mov r3 WP
and r5 r1 136
skipeq r5 0
jmp searchBadSecond
load8 r5 r1
skipneq r5 r3
jmp searchNext ; guarded
label searchBadSecond
inc2 r1
and r5 r1 136
skipeq r5 0
jmp searchTakeMove
load8 r5 r1
skipneq r5 r3
jmp searchNext ; guarded
label searchTakeMove
push16 r0
call stateSave
; moves from qsearch nodes don't need the hash key kept up to date
mov r5 r4
inc16 r5
load16 r1 r5 ; stage
cmp r1 r1 2
mov r2 0
skipneq r1
mov r2 1
store8 hashOff r2
mov r0 r6
dec16 r0
load16 r0 r0 ; the move again
call makeMove
push16 r0
call moverInCheckFast
skipeq r0 0
jmp searchIllegal
load16 r4 fp
mov r5 r4
inc10 r5
load16 r0 r5
inc r0
store16 r5 r0
; Child search, with late move reductions and PVS. R (pushed while the child is searched): quiet moves from
; the 4th legal move on at depth>=3, not in check, are searched 1 ply shallower (2 from the 10th). Every move
; after the first gets a null window (-alpha-1,-alpha), except in qsearch. A null window or reduced search
; that beats alpha is searched again, at full depth with the full window.
mov r3 0
mov r5 r4
inc16 r5
load16 r1 r5 ; stage
skipeq r1 1
jmp searchNoReduce
inc2 r5
load16 r1 r5 ; in check
skipeq r1 0
jmp searchNoReduce
mov r5 r4
inc6 r5
load16 r1 r5 ; depth
skipges r1 3
jmp searchNoReduce
skipge r0 4 ; legal
jmp searchNoReduce
mov r3 1
skiplt r0 10
mov r3 2
label searchNoReduce
push16 r3 ; R
mov r5 r4
inc2 r5
load16 r1 r5 ; alpha
inc2 r5
load16 r0 r5 ; beta
inc2 r5
load16 r2 r5 ; depth
dec r2
sub r2 r2 r3
call searchIsPvsMove
skipeq r3 0
jmp searchWindowFull
mov r0 r1
inc r0 ; null window: beta=alpha+1
label searchWindowFull
mov r3 0
sub r0 r3 r0
sub r1 r3 r1
call searchChild
; search again?
load16 r4 fp
mov r5 r4
inc2 r5
load16 r1 r5 ; alpha
skipgts r0 r1
jmp searchChildDone ; score<=alpha
mov r5 r6
dec2 r5
load16 r3 r5 ; R
skipeq r3 0
jmp searchResearch
call searchIsPvsMove
skipeq r3 0
jmp searchChildDone ; it was a full window
mov r5 r4
inc4 r5
load16 r1 r5 ; beta
skiplts r0 r1
jmp searchChildDone ; fails high anyway
label searchResearch
mov r5 r4
inc2 r5
load16 r1 r5 ; alpha
inc2 r5
load16 r0 r5 ; beta
inc2 r5
load16 r2 r5 ; depth
dec r2
mov r3 0
sub r0 r3 r0
sub r1 r3 r1
call searchChild
label searchChildDone
dec2 r6 ; drop R
push16 r0
; take back: [move] [state (7 words)] [undo] [child score]
mov r0 r6
dec20 r0
load16 r0 r0
mov r1 r6
dec4 r1
load16 r1 r1
call unmakeMove
pop16 r3 ; score
dec2 r6 ; undo
call stateRestore
dec2 r6 ; move
load8 r5 stopFlag
skipeq r5 0
jmp searchReturnZero
load16 r4 fp
mov r5 r4
inc8 r5
load16 r0 r5 ; best
skipgts r3 r0
jmp searchNext
store16 r5 r3
mov r5 r4
inc4 r5
load16 r0 r5 ; beta
skiplts r3 r0
jmp searchCutoff
dec2 r5
load16 r0 r5 ; alpha
skipgts r3 r0
jmp searchNext
store16 r5 r3
load16 r0 r6 ; the move (just popped)
call pvUpdate
jmp searchNext
label searchCutoff
; a quiet move that cut off becomes the first killer for this ply (the old first becomes the second)
mov r5 r4
inc16 r5
load16 r0 r5 ; stage
mov r1 1
skipeq r0 r1
jmp searchCutoffDone
load8 r0 ply
skiplt r0 KillerPlies
jmp searchCutoffDone
shl r0 r0 2
mov r1 killers
add r0 r0 r1 ; &killers[ply][0]
mov r1 r4
inc12 r1
load16 r1 r1
dec2 r1
load16 r1 r1 ; the move (just before the cursor)
load16 r2 r0
skipneq r1 r2
jmp searchCutoffDone ; already the first
store16 r0 r1
inc2 r0
store16 r0 r2
label searchCutoffDone
mov r0 r3
jmp searchReturn
label searchIllegal
pop16 r1
mov r0 r6
dec16 r0
load16 r0 r0
call unmakeMove
call stateRestore
dec2 r6
jmp searchNext
; End of a stage: after the captures (stage 0) generate the quiet moves over the captures' space (stage 1);
; after the quiet moves or the qsearch captures, finish.
label searchStageEnd
load16 r4 fp
mov r5 r4
inc16 r5
load16 r0 r5 ; stage
; after the PV move (stage 4), the captures (over its space)
skipeq r0 4
jmp searchStageEndNotPv
mov r0 0
store16 r5 r0 ; stage 0
mov r6 r4
inc26 r6
jmp searchGenCaps
label searchStageEndNotPv
skipeq r0 0
jmp searchDone
; Futility pruning: at depth 1, not in check, if eval+FutilityMargin<=alpha no quiet move is likely to
; reach alpha, so skip them. The result is then at most max(best, eval+margin), an upper bound (and with no
; legal captures it's not mate or stalemate: we haven't looked).
inc2 r5
load16 r0 r5 ; in check
skipeq r0 0
jmp searchQuiets
mov r5 r4
inc6 r5
load16 r0 r5 ; depth
skipeq r0 1
jmp searchQuiets
mov r5 r4
inc22 r5
load16 r0 r5 ; eval
add r0 r0 FutilityMargin
mov r5 r4
inc2 r5
load16 r1 r5 ; alpha
skiples r0 r1
jmp searchQuiets
mov r5 r4
inc8 r5
load16 r1 r5 ; best
skiples r0 r1
store16 r5 r0
inc2 r5
mov r0 1
store16 r5 r0 ; legal (as far as we know)
jmp searchDone
; quiet moves next: generate them over the captures' space, then bring the killer moves to the front
label searchQuiets
mov r5 r4
inc16 r5
mov r0 1
store16 r5 r0 ; stage 1
inc2 r5
load16 r0 r5
store8 inCheck r0 ; (for castling)
mov r6 r4
inc26 r6
mov r5 r4
inc12 r5
store16 r5 r6
call genQuiets
load16 r4 fp
mov r5 r4
inc14 r5
store16 r5 r6
call killersFirst
jmp searchNext
; All moves searched: return the best score, or mate/stalemate if there were no legal moves
label searchDone
load16 r4 fp
mov r5 r4
inc10 r5
load16 r0 r5 ; legal
skipeq r0 0
jmp searchReturnBest
inc8 r5
load16 r0 r5 ; in check
skipneq r0 0
jmp searchReturnZero ; stalemate
load8 r0 ply
mov r1 NegMate
add r0 r1 r0
jmp searchReturn
label searchReturnBest
mov r5 r4
inc8 r5
load16 r0 r5
jmp searchReturn
; searchReturnZero/searchReturn: return 0 / r0 from a search or qsearch node, popping its frame
label searchReturnZero
mov r0 0
label searchReturn
mov r5 fp
load16 r4 r5
load16 r3 r4
store16 r5 r3
mov r6 r4
ret

; A leaf goes to qsearch, which doesn't look for repetitions, so check here for one after a quiet move from a
; full-width node (captures and moves from qsearch can't repeat a position, and qsearch nodes don't keep the
; hash key).
label searchLeaf
load16 r4 fp
skipneq r4 0
jmp searchLeafRep ; a root move (the root has no frame)
mov r5 r4
inc16 r5
load16 r5 r5
mov r3 1
skipeq r5 r3
jmp qsearch ; the parent's stage isn't quiet moves
label searchLeafRep
push16 r0
push16 r1
load16 r1 hashKey
call repetition
mov r2 r0
pop16 r1
pop16 r0
cmp r2 r2 r2
skipneqz r2
jmp qsearch
mov r0 0
ret

; searchChild(r0=alpha, r1=beta, r2=depth) - searches the position after a move, one ply further from the root,
; returning r0=the score from our point of view (the child's negated)
label searchChild
mov r5 ply
load8 r3 r5
inc r3
store8 r5 r3
call search
mov r5 ply
load8 r3 r5
dec r3
store8 r5 r3
mov r3 0
sub r0 r3 r0
ret

; searchIsPvsMove() - (r4=frame) returns r3=0 if the current move gets a null window first (not the first legal
; move, and not in qsearch), else 1. Preserves r0-r2, r4.
label searchIsPvsMove
mov r5 r4
inc16 r5
load16 r3 r5 ; stage
mov r5 2
skipneq r3 r5
jmp searchIsPvsMoveNo
mov r5 r4
inc10 r5
load16 r3 r5 ; legal
mov r5 1
skipgt r3 r5
jmp searchIsPvsMoveNo
mov r3 0
ret
label searchIsPvsMoveNo
mov r3 1
ret

; moverInCheckFast() - moverInCheck after makeMove in the search, skipping the attack test when the move can't
; have exposed the mover's king: not a king move or special move, not made in check (from the frame's flag,
; which qsearch frames set as they don't know), and from a square not on a line with the king.
label moverInCheckFast
load8 r0 mkPiece
and r0 r0 7
mov r1 6
skipneq r0 r1
jmp moverInCheck ; king move
load16 r0 mkMove
skip3 r0
jmp moverInCheckFastNotSpecial
jmp moverInCheck
label moverInCheckFastNotSpecial
load16 r1 fp
inc18 r1
load16 r1 r1
skipeq r1 0
jmp moverInCheck ; we were in check
; the mover's king square (stm has flipped: the mover is the other side)
load8 r1 stm
mov r2 bList
skipeq r1 0
mov r2 wList
load8 r2 r2 ; king square (index 0)
shr r0 r0 8
and r0 r0 119 ; from
sub r0 r0 r2
mov r1 alignTable
add r0 r0 r1
add r0 r0 119
load8 r0 r0
skipeq r0 0
jmp moverInCheck ; on a line with the king
mov r0 0
ret

; nodeTick() - counts a node, and sets stopFlag when out of time. Preserves r0-r4.
label nodeTick
push16 r0
push16 r1
; stack high water mark (RAM use)
mov r0 ramMax
load16 r1 r0
skiple r6 r1
store16 r0 r6
call nodesInc
mov r0 tickCount
load8 r1 r0
dec r1
store8 r0 r1
skipeq r1 0
jmp nodeTickDone
mov r1 TickInterval
store8 r0 r1
call pollHook
; node limit: stop once nodes>=nodeLimit (both 32 bit, big endian)
mov r0 nodeLimit
load16 r1 r0
inc2 r0
load16 r0 r0
or r0 r0 r1
skipneq r0 0
jmp nodeTickTime ; no limit
push16 r2
load16 r0 nodes
load16 r1 nodeLimit
cmp r2 r0 r1 ; high words
skipeq r2
jmp nodeTickNodesCmp
mov r0 nodes
inc2 r0
load16 r0 r0
mov r1 nodeLimit
inc2 r1
load16 r1 r1
cmp r2 r0 r1 ; low words
label nodeTickNodesCmp
mov r1 r2
pop16 r2
skipge r1
jmp nodeTickTime ; nodes<limit
mov r0 stopFlag
mov r1 1
store8 r0 r1
jmp nodeTickDone
label nodeTickTime
load16 r1 timeLimit
skipneq r1 0
jmp nodeTickDone
push16 r2
mov r0 SyscallIdTimeMonotonic16ms
syscall
load16 r2 searchStart
sub r0 r0 r2
pop16 r2
skipge r0 r1
jmp nodeTickDone
mov r0 stopFlag
mov r1 1
store8 r0 r1
label nodeTickDone
pop16 r1
pop16 r0
ret
