; search.s - alpha-beta (fail-soft negamax) with quiescence, for one node and its subtree (root.s runs it)
;
; Each search/qsearch call has a frame on the stack (fp points at it), followed by its move list (generated
; onto the stack), then per move the saved state while the child is searched:
;   frame: [old fp] [alpha] [beta] [depth] [best] [legal] [cursor] [end] [stage] [in check] [hash key] [eval]
;          [PV move]
;   per move: [move] [state: castle and phase, epSq, scoreMg, scoreEg, hash key, structMg, structEg, pawn files] [undo]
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
; futility pruning of quiet moves at depth 1, the history rule (searchHist), and delta pruning in qsearch. PVS: moves after the first get a
; null window first. The margins were tuned with SPSA in tools/csim (see the README). There are no late move
; reductions: with the tuned margins they gained nothing at the depths the board reaches.
; Horizon evasions: a node at depth 0 whose king is in check is searched one ply more, full width.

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
ab lastQuiet 1 ; for qsearch: 0 if the side to move is known not to be in check, else 1
aw ramMax 1 ; highest stack pointer seen in the search
aw ramLimit 1 ; 0x8000+RamLimit-RamListMax
const NullMinPhase 3 ; no null move with less material than this (phase weights), where zugzwang is likely
const RfpMargin 27 ; reverse futility margin per ply of depth
const FutilityMargin 268 ; depth 1: skip quiet moves when eval+this can't reach alpha
; The history rule (searchHist): skip a quiet move to a square with a history below HistGood, if eval+its gain-HistMargin can't
; reach alpha (HistPawn more for a pawn, whose structure changes too). Per ply of depth over 1, histDeep is added: with little
; time (a soft limit below HistTime ms) it's best to skip more at higher depths, with more time (or no limit) less.
const HistGood 77
const HistMargin 18
const HistPawn 42
const HistDeepQuick 65519 ; -17
const HistDeepSlow 40
const HistTime 5000
aw histDeep 1 ; set by rootSearch
const HistInitWord 9766 ; the histories at the start of a search: 38 (two at a time)
const HistPhase 12 ; use the middle game values from this phase on, else the end game's
const DeltaPerRank 280 ; qsearch: a victim's rough value per pieceRankTable rank (P 1, N/B 3, R 5, Q 9)

;
; Frame fields are words, big endian: small ones (depth, legal, stage, in check) are read with one load8 of their low byte.

; qsearch(r0=alpha, r1=beta) - returns r0=score: captures only, with the static evaluation as a lower bound
; ("stand pat"). It builds the same frame as search, with stage 2 (captures only), then shares search's move
; loop. It stands pat even in check: checks at the horizon don't get here (see searchHorizon), and deeper
; qsearch nodes don't test for one. qsearchChild is for a move from a qsearch node, qsearch (with lastQuiet set)
; for the first one.
label qsearchChild
; empty this ply's PV row (pvClear, pv.s)
load8 r3 ply
skiplt r3 PvPlies
jmp qsearchChildNoPv
mov r5 pvRowTable
add r3 r3 r5
load8 r3 r3
mov r5 pvTable
add r3 r3 r5
mov r5 0
store16 r3 r5
label qsearchChildNoPv
mov r3 1
store8 lastQuiet r3
label qsearch
; count the node, and every TickInterval nodes see whether to stop (nodeTick)
load16 r3 ramMax ; the stack's high water mark (RAM use)
skiple r6 r3
store16 ramMax r6
load16 r3 nodesLow
inc r3
store16 nodesLow r3
skipneq r3 0
call nodesCarry
and r3 r3 TickMask
skipneq r3 0
call nodeTick
mov r4 r0
call evaluate ; (keeps r1 and r4)
mov r2 r0
mov r0 r4
skiplts r2 r1
jmp qsearchStandPat ; eval>=beta
skiples r2 r0
mov r0 r2 ; alpha=max(alpha, eval)
; when even winning a queen (plus some) can't reach alpha, don't generate the captures
mov r3 1400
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
load16 r4 fp
store16 fp r6
push16 r4
push16 r0
push16 r1
mov r3 0
push16 r3 ; depth
push16 r2 ; best=eval
mov r3 1
push16 r3 ; legal
load16 r3 fp
add r3 r3 FrameSize
push16 r3 ; cursor
push16 r3 ; end
mov r3 2
push16 r3 ; stage
mov r4 r2
load8 r0 lastQuiet
skipeq r0 0
call maybeInCheck ; (keeps r4)
push16 r0 ; in check, or possibly (for the test for moves that expose the king)
load16 r3 hashKey
push16 r3 ; hash key
push16 r4 ; eval
mov r3 0
push16 r3 ; PV move: none
call genCaps
load16 r4 fp
mov r5 r4
inc14 r5
store16 r5 r6
jmp searchNextFrame
label qsearchStandPat
mov r0 r2
ret
; search(r0=alpha, r1=beta, r2=depth) - returns r0=score (fail soft)
;
; Depth 0 goes to qsearch, unless in check (searchHorizon). Otherwise: push the frame, return 0 for a repetition (no check extension: it
; cost more than it found at the board's depths), then loop over the moves in stages (captures best first, then quiet moves). For each move: make it, skip it
; if it left our king attacked, search the child with the window negated, take it back, and update
; best/alpha, returning at once on a beta cutoff. With no legal moves it's mate (-Mate+ply) or stalemate (0).
label search
; empty this ply's PV row (pvClear, pv.s)
load8 r3 ply
skiplt r3 PvPlies
jmp searchNoPv
mov r5 pvRowTable
add r3 r3 r5
load8 r3 r3
mov r5 pvTable
add r3 r3 r5
mov r5 0
store16 r3 r5
label searchNoPv
load16 r3 ramLimit
skiplt r6 r3
jmp searchLeafUnknown ; out of RAM for more full-width plies
skipgts r2 0
jmp searchHorizon
label searchNode ; (r2=0: in check at the horizon, so depth 1 with the check test already done)
; count the node, and every TickInterval nodes see whether to stop (nodeTick)
load16 r3 ramMax ; the stack's high water mark (RAM use)
skiple r6 r3
store16 ramMax r6
load16 r3 nodesLow
inc r3
store16 nodesLow r3
skipneq r3 0
call nodesCarry
and r3 r3 TickMask
skipneq r3 0
call nodeTick
load16 r4 fp
store16 fp r6
push16 r4 ; old fp
push16 r0 ; alpha
push16 r1 ; beta
mov r3 r2
skipneq r2 0
mov r3 1
push16 r3 ; depth
mov r3 NegInf
push16 r3 ; best
mov r3 0
push16 r3 ; legal
push16 r3 ; cursor
push16 r3 ; end
push16 r3 ; stage
mov r0 1
skipneq r2 0
jmp searchCheckKnown
call sideInCheckFast
label searchCheckKnown
push16 r0 ; in check
load16 r1 hashKey
push16 r1 ; hash key
; a repeated position is a draw
load16 r4 fp
load16 r4 r4 ; the parent's frame
call repetition
skipeq r0 0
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
load8 r1 r4 19 ; in check
skipeq r1 0
jmp searchGen
mov r5 r4
inc4 r5
load16 r1 r5 ; beta
mov r3 MateNear
skiplts r1 r3
jmp searchGen ; no pruning near mate scores
load8 r2 r4 7 ; depth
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
skipge r3 NullMinPhase
jmp searchGen
load16 r3 r4 ; parent's frame
skipneq r3 0
jmp searchNullOk ; (the root has no frame)
load8 r3 r3 17
skipneq r3 3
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
; no move was made, and the side to move isn't in check (or our last move had been illegal): tell maybeInCheck so with a king
; move from and to the king's own square
mov r5 wList
load8 r3 stm
skipeq r3 0
mov r5 bList
load8 r3 r5
shl r5 r3 8
or r3 r3 r5
store16 mkMove r3
mov r3 WK
store8 mkPiece r3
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
label searchNextFrame ; (r4=fp; the moves end at the stack pointer)
mov r5 r4
inc12 r5
load16 r0 r5 ; cursor
skiplt r0 r6
jmp searchStageEnd
load8 r2 r4 17 ; stage
skipneq r2 1
jmp searchTakeFirst
mov r3 r0
inc2 r3
skipneq r3 r6
jmp searchTakeFirst ; the last capture: nothing to choose from
; pick the best capture: the most valuable victim, then the least valuable attacker (r2=best so far, r3=its key)
mov r2 r0
mov r3 0
label searchPickLoop
load16 r4 r0
and r1 r4 119
shr r4 r4 8
and r4 r4 119
mov r5 BoardBase
or r1 r1 r5
or r4 r4 r5
load8 r1 r1 ; victim
load8 r4 r4 ; attacker
mov r5 pieceRankTable
add r1 r1 r5
add r4 r4 r5
load8 r1 r1
load8 r4 r4
shl r1 r1 4
sub r1 r1 r4
skipgt r1 r3
jmp searchPickNext
mov r3 r1
mov r2 r0
label searchPickNext
inc2 r0
skipge r0 r6
jmp searchPickLoop
; the move at the cursor takes its place in the list
load16 r4 fp
mov r5 r4
inc12 r5
load16 r1 r5
load16 r3 r1
load16 r0 r2
store16 r2 r3
inc2 r1
store16 r5 r1
load8 r2 r4 17
jmp searchTaken
label searchTakeFirst
load16 r3 r0
inc2 r0
store16 r5 r0
mov r0 r3
label searchTaken ; r0=move, r2=stage, r4=frame
; at a PV node, after the PV move: skip it, and the rest of the search isn't on the PV any more
mov r5 r4
inc24 r5
load16 r1 r5 ; PV move
skipneq r1 0
jmp searchTakeNotPv
skipneq r2 4
jmp searchTakeNotPv
mov r3 0
store8 followPv r3
skipneq r0 r1
jmp searchNextFrame ; searched already
label searchTakeNotPv
; Delta pruning in qsearch: if even winning the victim can't lift the eval to alpha, skip
; the move, and the rest too, as they come in MVV order (but not promotions, which gain more)
skipneq r2 1
jmp searchHist
skipeq r2 2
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
mov r3 DeltaPerRank
mul r2 r2 r3
mov r5 r4
inc22 r5
load16 r3 r5 ; eval
add r2 r2 r3
mov r5 r4
inc2 r5
load16 r3 r5 ; alpha
skipgts r2 r3
jmp searchStageEnd ; eval+victim<=alpha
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
jmp searchNextFrame ; guarded
label searchBadSecond
inc2 r1
and r5 r1 136
skipeq r5 0
jmp searchTakeMove
load8 r5 r1
skipneq r5 r3
jmp searchNextFrame ; guarded
label searchTakeMove
push16 r0
; stateSave, inline
load16 r1 castle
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
; moves from qsearch nodes (stage 2) don't need the hash key kept up to date
load8 r1 r4 17
and r1 r1 2
store8 hashOff r1
call makeMove
push16 r0
; does it leave our king attacked? Only possible for a king move or special move (but not a double push), when we were in check
; (or may have been), or from a square on a line with the king
load8 r1 mkPiece
and r1 r1 7
skipneq r1 6
jmp searchMoverTest
load16 r0 mkMove
skip3 r0
jmp searchMoverNormal
mov r5 FlagKindMask
and r1 r0 r5
skipeq r1 FlagDouble
jmp searchMoverTest
label searchMoverNormal
load16 r4 fp
load8 r1 r4 19 ; in check
skipeq r1 0
jmp searchMoverTest
load8 r1 stm ; (flipped: the mover is the other side)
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
skip0 r0
jmp searchLegal
label searchMoverTest
call moverInCheck
skipeq r0 0
jmp searchIllegal
load16 r4 fp
label searchLegal
mov r5 r4
load8step r3 r5 11
inc r3
store8 r5 r3 ; legal
; Child search, with PVS: every move after the first gets a null window (-alpha-1,-alpha), except in qsearch,
; and is searched again with the full window if it beats alpha.
mov r5 r4
inc2 r5
load16 r1 r5 ; alpha
load8 r2 r4 17 ; stage
skipneq r2 2
jmp searchQuiesce
skiple r3 1
jmp searchNullWindow
inc2 r5
load16 r0 r5 ; beta
jmp searchWindowSet
label searchNullWindow
mov r0 r1
inc r0 ; beta=alpha+1
label searchWindowSet
load8 r2 r4 7 ; depth
dec r2
mov r3 0
sub r0 r3 r0
sub r1 r3 r1
load8 r3 ply
inc r3
store8 ply r3
call search
load8 r3 ply
dec r3
store8 ply r3
mov r3 0
sub r0 r3 r0 ; from our point of view
; search again?
load16 r4 fp
mov r5 r4
inc2 r5
load16 r1 r5 ; alpha
skipgts r0 r1
jmp searchChildDone ; score<=alpha
load8 r3 r4 11
skipgt r3 1
jmp searchChildDone ; it was a full window
inc2 r5
load16 r2 r5 ; beta
skiplts r0 r2
jmp searchChildDone ; fails high anyway
call remakeMove
mov r3 0
sub r0 r3 r2
sub r1 r3 r1
load8 r2 r4 7 ; depth
dec r2
load8 r3 ply
inc r3
store8 ply r3
call search
load8 r3 ply
dec r3
store8 ply r3
mov r3 0
sub r0 r3 r0 ; from our point of view
jmp searchChildDone
label searchQuiesce ; (r1=alpha)
inc2 r5
load16 r0 r5 ; beta
mov r3 0
sub r0 r3 r0
sub r1 r3 r1
load8 r3 ply
inc r3
store8 ply r3
call qsearchChild
load8 r3 ply
dec r3
store8 ply r3
mov r3 0
sub r0 r3 r0 ; from our point of view
label searchChildDone
; take back: [move] [state (8 words)] [undo]
pop16 r1 ; undo
push16 r0 ; score
mov r0 r6
dec20 r0
load16 r0 r0
call unmakeMove
pop16 r3 ; score
; stateRestore, inline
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
dec2 r6 ; move
load8 r5 stopFlag
skipeq r5 0
jmp searchReturnZero
load16 r4 fp
; a quiet move (when not in check) counts in its square's history: a quarter of the way up to 255 if it beat alpha, else down by a 16th
load8 r5 r4 17
skipeq r5 1
jmp searchHistDone
load8 r5 r4 19
skipeq r5 0
jmp searchHistDone
load16 r0 r6 ; the move (just popped)
and r0 r0 119
load8 r1 stm
shl r1 r1 3
or r0 r0 r1
mov r5 histTo
add r0 r0 r5
load8 r1 r0
mov r5 r4
inc2 r5
load16 r2 r5 ; alpha
skipgts r3 r2
jmp searchHistDown
xor r2 r1 255
shr r2 r2 2
add r1 r1 r2
store8 r0 r1
jmp searchHistDone
label searchHistDown
shr r2 r1 4
sub r1 r1 r2
store8 r0 r1
label searchHistDone
mov r5 r4
inc8 r5
load16 r0 r5 ; best
skipgts r3 r0
jmp searchNextFrame
store16 r5 r3
mov r5 r4
inc4 r5
load16 r0 r5 ; beta
skiplts r3 r0
jmp searchCutoff
dec2 r5
load16 r0 r5 ; alpha
skipgts r3 r0
jmp searchNextFrame
store16 r5 r3
load16 r0 r6 ; the move (just popped)
call pvUpdate
jmp searchNext
label searchCutoff
; a quiet move that cut off becomes the first killer for this ply (the old first becomes the second)
load8 r0 r4 17 ; stage
skipeq r0 1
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
; The history rule, for quiet moves when not in check: found by letting a program look for cheap facts which tell the quiet moves
; that beat alpha from those that don't (see the README). Skip the move if its square's history (histTo) is bad and the
; static evaluation after it wouldn't reach alpha, unless it gives check (discovered checks aren't noticed: rare, and not worth it).
label searchHist ; r0=move, r4=frame
load8 r1 r4 19 ; in check
skipeq r1 0
jmp searchTakeMove
and r3 r0 119 ; to
load8 r1 stm
shl r1 r1 3
or r1 r1 r3
mov r5 histTo
add r1 r1 r5
load8 r1 r1
skiplt r1 HistGood
jmp searchTakeMove
; what the move gains in the piece-square tables
mov r5 BoardBase
or r3 r3 r5
shr r2 r0 8
and r2 r2 119
or r2 r2 r5
load8 r5 r2 ; the piece
and r4 r5 7 ; its type
shl r1 r4 7
skip5 r5
jmp searchHistBlack
load16 r5 zoneBaseW
jmp searchHistTables
label searchHistBlack
xor r2 r2 112
xor r3 r3 112
load16 r5 zoneBaseB
label searchHistTables
add r1 r1 r5
add r2 r2 r1
add r3 r3 r1
load8 r1 phase
skiplt r1 HistPhase
jmp searchHistMg
load8step r1 r3 8
load8step r5 r2 8
jmp searchHistGain
label searchHistMg
load8 r1 r3
load8 r5 r2
label searchHistGain
sub r3 r1 r5
skipneq r4 4
add r3 r3 HistPawn
load16 r5 fp
sub r3 r3 HistMargin
load8 r1 r5 7 ; depth
dec r1
load16 r2 histDeep
mul r1 r1 r2
add r3 r3 r1
inc2 r5
load16 r2 r5 ; alpha
add r5 r5 20
load16 r1 r5 ; eval
add r3 r3 r1
skiples r3 r2
jmp searchHistTake
; does it give check? (r4=type)
mov r5 FlagKindMask
and r1 r0 r5
skipneq r1 0
jmp searchHistNormal
skipeq r1 FlagDouble
jmp searchHistTake ; castling: see
label searchHistNormal
mov r5 bList
load8 r2 stm
skipeq r2 0
mov r5 wList
load8 r5 r5 ; the enemy king's square
and r3 r0 119 ; to
mov r2 alignTable
add r2 r2 119
add r2 r2 r3
sub r2 r2 r5
load8 r2 r2
mov r1 checkMaskTable
add r1 r1 r4
load8 r1 r1
and r1 r1 r2
skipneq r1 0
jmp searchHistSkip
skipneq r4 5
jmp searchHistTake ; a knight
skipneq r4 4
jmp searchHistPawn
; a slider in line with the king: is the way clear? (r3=square, r5=king, r1=step)
mov r1 0
and r2 r3 7
and r4 r5 7
skipge r2 r4
inc r1
skiple r2 r4
dec r1
and r2 r3 112
and r4 r5 112
skipge r2 r4
add r1 r1 16
skiple r2 r4
sub r1 r1 16
mov r2 BoardBase
or r3 r3 r2
or r5 r5 r2
label searchHistRay
add r3 r3 r1
skipneq r3 r5
jmp searchHistTake
load8 r2 r3
skip6 r2
jmp searchHistSkip
jmp searchHistRay
label searchHistPawn ; it attacks the squares 15 and 17 ahead
sub r1 r5 r3
load8 r2 stm
skipneq r2 0
jmp searchHistPawnWhite
sub r1 r3 r5
label searchHistPawnWhite
skipneq r1 15
jmp searchHistTake
skipneq r1 17
jmp searchHistTake
label searchHistSkip ; the score is at most alpha, and there is a legal move (as far as we know)
load16 r4 fp
mov r5 r4
inc2 r5
load16 r1 r5
mov r5 r4
inc8 r5
load16 r2 r5 ; best
skipges r2 r1
store16 r5 r1
load8step r1 r4 11
skipneq r1 0
inc r1
store8 r4 r1
jmp searchNext
label searchHistTake
load16 r4 fp
jmp searchTakeMove
label searchIllegal
pop16 r1
mov r0 r6
dec18 r0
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
load8 r0 r4 19 ; in check
skipeq r0 0
jmp searchQuiets
load8 r0 r4 7 ; depth
skipeq r0 1
jmp searchQuiets
mov r5 r4
inc22 r5
load16 r0 r5 ; eval
mov r5 FutilityMargin
add r0 r0 r5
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
load8 r0 r4 19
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
jmp searchNextFrame
; All moves searched: return the best score, or mate/stalemate if there were no legal moves
label searchDone
load16 r4 fp
load8 r0 r4 11 ; legal
skipeq r0 0
jmp searchReturnBest
load8 r0 r4 19 ; in check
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
load16 r6 fp
load16 r3 r6
store16 fp r3
ret

; Depth 0: after a full-width node's move that gives check, search the evasions full width, one ply more (+54 +/- 3
; Elo at 180+2, +43 +/- 5 at 600+5). That also finds the mates which standing pat misses. The extended node's own
; children can be extended once more; after that (ply over rootDepth+1) they stand pat.
label searchHorizon
load8 r3 rootDepth
inc r3
load8 r4 ply
skiple r4 r3
jmp searchLeafUnknown
push16 r0
push16 r1
call sideInCheckFast
mov r2 r0
pop16 r1
pop16 r0
skipeq r2 0
jmp searchHorizonCheck
store8 lastQuiet r2 ; not in check
jmp searchLeaf
label searchHorizonCheck
mov r2 0
jmp searchNode

; A leaf goes to qsearch, which doesn't look for repetitions, so check here for one after a quiet move from a
; full-width node (captures and moves from qsearch can't repeat a position, and qsearch nodes don't keep the
; hash key).
label searchLeafUnknown
mov r3 1
store8 lastQuiet r3
label searchLeaf
load16 r4 fp
skipneq r4 0
jmp searchLeafRep ; a root move (the root has no frame)
load8 r3 r4 17
skipeq r3 1
jmp qsearch ; the parent's stage isn't quiet moves
label searchLeafRep
push16 r0
push16 r1
load16 r1 hashKey
call repetition
mov r2 r0
pop16 r1
pop16 r0
skipneq r2 0
jmp qsearch
mov r0 0
ret

; remakeMove() - for searching a move's position again: sets makeMove's mkMove and mkPiece to it again, for maybeInCheck.
; Called with the move, the state and the undo word on top of the stack. Uses r3, r5.
label remakeMove
mov r3 r6
dec22 r3
load16 r3 r3
store16 mkMove r3
and r3 r3 119
mov r5 BoardBase
or r3 r3 r5
load8 r3 r3
store8 mkPiece r3 ; (a promotion's new piece: maybeInCheck doesn't look at it for those)
ret

; sideInCheckFast() - sideInCheck just after makeMove (or remakeMove), most often without testing for attacks.
; maybeInCheck() - returns r0=0 if the move just made can't have given check, else 1: a piece could give check from the to
; square if that is on a line it moves along with the enemy king, or a knight's move away; and a discovered check needs the
; from square to be on a line with the king. Special moves (other than double pushes) always might. Uses r0-r3, r5.
db checkMaskTable 0,8,4,12,8,2,0,0 ; by piece type: the bits of alignTable (tables.s) for the way it gives check
label sideInCheckFast
call maybeInCheck
skipneq r0 0
ret
jmp sideInCheck
label maybeInCheck
load16 r0 mkMove
skip3 r0
jmp maybeInCheckNormal
mov r5 FlagKindMask
and r1 r0 r5
skipeq r1 FlagDouble
jmp maybeInCheckYes
label maybeInCheckNormal
mov r2 wList
load8 r1 stm
skipeq r1 0
mov r2 bList
load8 r2 r2 ; the king to move's square
mov r3 alignTable
add r3 r3 119
sub r3 r3 r2
shr r1 r0 8
and r1 r1 119
add r1 r1 r3
load8 r1 r1 ; from
skip0 r1
jmp maybeInCheckTo
label maybeInCheckYes
mov r0 1
ret
label maybeInCheckTo
and r1 r0 119
add r1 r1 r3
load8 r1 r1 ; to
load8 r2 mkPiece
and r2 r2 7
mov r5 checkMaskTable
add r2 r2 r5
load8 r2 r2
and r0 r1 r2
skipeq r0 0
mov r0 1
ret

; nodesCarry() - after the low word wrapped to 0. Uses r3 (left 0).
label nodesCarry
load16 r3 nodes
inc r3
store16 nodes r3
mov r3 0
ret

; nodeTick() - every TickInterval nodes: polls the front end, and sets stopFlag when out of time or nodes. Preserves r0-r4.
label nodeTick
push16 r0
push16 r1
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
