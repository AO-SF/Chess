; search.s - alpha-beta (fail-soft negamax) with quiescence, iterative deepening at the root, time control,
; and the UCI 'go' command.
;
; Each search/qsearch call has a frame on the stack (fp points at it), followed by its move list (generated
; onto the stack), then per move the saved state while the child is searched:
;   frame: [old fp] [alpha] [beta] [depth] [best] [legal] [cursor] [end] [stage] [in check] [hash key] [eval]
;   per move: [move] [state: castle and phase, epSq, scoreMg, scoreEg, hash key] [undo] ([child score])
; Repetitions: a node whose key matches the position 2, 4... plies earlier (found through the frames, then in
; histKeys for positions before the root) scores 0.
; Stage 0 = captures (picked best first by MVV-LVA), 1 = quiet moves (killers first, then in generated
; order), 2 = quiescence captures (no quiet stage follows), 3 = searching a null move (so the child doesn't
; try another).

const Inf 32000
const NegInf 33536 ; -32000
const Mate 30000
const NegMate 35536 ; -30000
const MateNear 29800 ; scores beyond this are mates
const MaxPly 40
; RAM: the stack may not grow past ramLimit+RamListMax (a node's frame, move list and child call). Nodes
; beyond that return their static eval. /tmp is 2.5 KB shared by all processes (and the shell and init take
; ~550 bytes of it, a telnet session ~700 more), so the limit is a UCI option: RamLimit, the RAM to use in all
; (from 0x8000), default RamDefault.
const RamListMax 200
const RamDefault 1500
const RamMin 1000
const RamMax 1900
const MaxDepth 40
const TickInterval 4 ; check the time (and node limit) every this many nodes: on the board 4 nodes take ~0.2 s

const FAlpha 2
const FrameSize 24

aw fp 1
ab ply 1
ab stopFlag 1
ab tickCount 1
aw timeLimit 1 ; ms, 0 for none
aw searchStart 1 ; ms (16 bit monotonic time)
ab depthLimit 1
aw pbCur 1
aw pbEnd 1
aw rootStart 1
aw rootEnd 1
aw rootCur 1
ab rootDepth 1
aw rootAlpha 1
aw rootBestScore 1
aw rootBestPtr 1
aw rootBestMove 1
const HistMax 8
aw histKeys HistMax ; keys of the game's positions, newest (the root) first
ab histCount 1
const KillerPlies 16
aw killers 32 ; two killer moves (quiet moves that caused a beta cutoff) per ply, for plies below KillerPlies
const NullMinPhase 3 ; no null move with less material than this (phase weights), where zugzwang is likely
const RfpMargin 150 ; reverse futility margin per ply of depth
const FutilityMargin 250 ; depth 1: skip quiet moves when eval+this can't reach alpha
const DeltaPerRank 100 ; qsearch: a victim's rough value per pieceRankTable rank (P 1, N/B 3, R 5, Q 9)
const DeltaMargin 200
aw ramMax 1 ; highest stack pointer seen in the search
aw ramLimit 1 ; 0x8000+RamLimit-RamListMax

db infoDepthStr 'info depth ',0
db infoScoreCpStr ' score cp ',0
db infoScoreMateStr ' score mate ',0
db infoNodesStr ' nodes ',0
db infoTimeStr ' time ',0
db infoPvStr ' pv ',0
db bestMoveStr 'bestmove ',0
db noMoveStr '0000',0
db infoRamStr 'info string ram ',0

; rootSearch() - iterative deepening; prints info lines and bestmove
label rootSearch
mov r0 SyscallIdTimeMonotonic16ms
syscall
mov r1 searchStart
store16 r1 r0
mov r0 stopFlag
mov r1 0
store8 r0 r1
mov r0 ply
store8 r0 r1
mov r0 fp
store16 r0 r1
mov r0 nodes
store16 r0 r1
inc2 r0
store16 r0 r1
mov r0 tickCount
mov r1 TickInterval
store8 r0 r1
mov r0 rootBestMove
mov r1 0
store16 r0 r1
mov r0 ramMax
store16 r0 r6
; clear the killers
mov r0 killers
mov r1 0
mov r2 KillerPlies
label rootClearKillers
store16 r0 r1
inc2 r0
store16 r0 r1
inc2 r0
dec r2
cmp r3 r2 r2
skipeqz r3
jmp rootClearKillers
; Root moves: generate them all onto the stack, then compact the legal ones down to [rootStart,rootEnd).
; They stay there for the whole search, the best so far moved to the front after each iteration.
call sideInCheck
mov r1 inCheck
store8 r1 r0
mov r0 rootStart
store16 r0 r6
mov r0 rootCur
store16 r0 r6
mov r0 rootEnd ; write pointer for legal moves
store16 r0 r6
call genCaps
call genQuiets
mov r0 rootAlpha ; (temporarily) end of the generated moves
store16 r0 r6
label rootFilterLoop
mov r0 rootCur
load16 r1 r0
mov r2 rootAlpha
load16 r2 r2
cmp r2 r1 r2
skiplt r2
jmp rootFilterDone
load16 r4 r1
inc2 r1
store16 r0 r1
push16 r4
call stateSave
mov r0 r4
call makeMove
push16 r0
call moverInCheck
pop16 r1
push16 r0
mov r0 r6
dec14 r0 ; the move, below the in check flag and the state
load16 r0 r0
call unmakeMove
pop16 r2 ; in check
call stateRestore
pop16 r0 ; move
cmp r2 r2 r2
skipeqz r2
jmp rootFilterLoop
mov r1 rootEnd
load16 r2 r1
store16 r2 r0
inc2 r2
store16 r1 r2
jmp rootFilterLoop
label rootFilterDone
mov r0 rootEnd
load16 r6 r0
mov r0 rootStart
load16 r0 r0
cmp r1 r0 r6
skipneq r1
jmp rootPrintBest ; no legal moves
load16 r1 r0
mov r2 rootBestMove
store16 r2 r1
mov r0 rootDepth
mov r1 0
store8 r0 r1
; Iterative deepening: search every root move to depth 1, 2, 3... until the depth limit, the time is up, or a
; mate is found. Each root move gets a full window below alpha (no aspiration or PVS).
label rootDepthLoop
mov r0 rootDepth
load8 r1 r0
inc r1
store8 r0 r1
mov r2 depthLimit
load8 r2 r2
cmp r2 r1 r2
skiple r2
jmp rootPrintBest
mov r0 NegInf
mov r1 rootAlpha
store16 r1 r0
mov r1 rootBestScore
store16 r1 r0
mov r0 0
mov r1 rootBestPtr
store16 r1 r0
mov r0 rootStart
load16 r0 r0
mov r1 rootCur
store16 r1 r0
label rootMoveLoop
mov r0 rootCur
load16 r1 r0
mov r2 rootEnd
load16 r2 r2
cmp r2 r1 r2
skiplt r2
jmp rootDepthDone
load16 r4 r1
inc2 r1
store16 r0 r1
push16 r4
call stateSave
mov r0 hashOff
mov r1 0
store8 r0 r1
mov r0 r4
call makeMove
push16 r0
mov r0 ply
mov r1 1
store8 r0 r1
; score=-search(-Inf, -alpha, depth-1), but after the first move first with a null window (-alpha-1, -alpha),
; searching again with the full window only if the move beats alpha
mov r0 rootAlpha
load16 r1 r0
mov r0 0
sub r1 r0 r1
mov r0 NegInf
mov r2 Inf
cmp r2 r1 r2
skipneq r2
jmp rootFullWindow ; the first move (alpha still -Inf)
mov r0 r1
dec r0 ; null window
label rootFullWindow
mov r2 rootDepth
load8 r2 r2
dec r2
push16 r0
call search
pop16 r1
mov r2 NegInf
cmp r2 r1 r2
skipneq r2
jmp rootSearched ; it was the full window
mov r1 0
sub r1 r1 r0 ; our score
mov r2 rootAlpha
load16 r2 r2
cmps r2 r1 r2
skipgt r2
jmp rootSearched ; no better than alpha
mov r2 stopFlag
load8 r2 r2
cmp r2 r2 r2
skipeqz r2
jmp rootSearched
mov r0 rootAlpha
load16 r1 r0
mov r0 0
sub r1 r0 r1
mov r0 NegInf
mov r2 rootDepth
load8 r2 r2
dec r2
call search
label rootSearched
mov r1 0
sub r0 r1 r0
mov r1 ply
mov r2 0
store8 r1 r2
pop16 r1 ; undo
push16 r0 ; score
mov r0 r6
dec14 r0 ; the move, below the score and the state
load16 r0 r0
call unmakeMove
pop16 r3
call stateRestore
dec2 r6
mov r0 stopFlag
load8 r0 r0
cmp r0 r0 r0
skipeqz r0
jmp rootDepthDone
mov r0 rootBestScore
load16 r1 r0
cmps r2 r3 r1
skipgt r2
jmp rootMoveLoop
store16 r0 r3
mov r0 rootCur
load16 r0 r0
dec2 r0
mov r1 rootBestPtr
store16 r1 r0
mov r0 rootAlpha
store16 r0 r3
jmp rootMoveLoop
label rootDepthDone
; a move that finished searching with the best score so far (even if stopped part way)
mov r0 rootBestPtr
load16 r0 r0
cmp r1 r0 r0
skipneqz r1
jmp rootPrintBest
load16 r1 r0
mov r2 rootBestMove
store16 r2 r1
; move it to the front, for the next iteration
mov r2 rootStart
load16 r2 r2
load16 r3 r2
store16 r2 r1
store16 r0 r3
call printInfo
mov r0 stopFlag
load8 r0 r0
cmp r0 r0 r0
skipeqz r0
jmp rootPrintBest
; stop on a mate score
mov r0 rootBestScore
load16 r0 r0
mov r1 MateNear
cmps r1 r0 r1
skiple r1
jmp rootPrintBest
mov r1 0
sub r0 r1 r0
mov r1 MateNear
cmps r1 r0 r1
skiple r1
jmp rootPrintBest
; don't start another iteration if half the time has gone
mov r0 timeLimit
load16 r1 r0
cmp r0 r1 r1
skipneqz r0
jmp rootDepthLoop
mov r0 SyscallIdTimeMonotonic16ms
syscall
mov r2 searchStart
load16 r2 r2
sub r0 r0 r2
mov r2 1
shr r1 r1 r2
cmp r0 r0 r1
skipge r0
jmp rootDepthLoop
label rootPrintBest
mov r0 rootStart
load16 r6 r0
; info string ram N (bytes of RAM used at most, from 0x8000)
mov r0 infoRamStr
call puts0
mov r0 ramMax
load16 r0 r0
mov r1 32768
sub r0 r0 r1
call putdec
mov r0 '\n'
call putc0
mov r0 bestMoveStr
call puts0
mov r0 rootBestMove
load16 r0 r0
cmp r1 r0 r0
skipneqz r1
jmp rootPrintNoMove
call printMove
jmp rootPrintBestEnd
label rootPrintNoMove
mov r0 noMoveStr
call puts0
label rootPrintBestEnd
mov r0 '\n'
call putc0
ret

; printInfo() - info depth D score cp S|mate N nodes N time T pv M
label printInfo
mov r0 infoDepthStr
call puts0
mov r0 rootDepth
load8 r0 r0
call putdec
mov r0 rootBestScore
load16 r0 r0
mov r1 MateNear
cmps r1 r0 r1
skipgt r1
jmp printInfoNotMateWin
mov r0 infoScoreMateStr
call puts0
mov r0 rootBestScore
load16 r1 r0
mov r0 Mate
sub r0 r0 r1
inc r0
mov r1 1
shr r0 r0 r1
call putdec
jmp printInfoScoreDone
label printInfoNotMateWin
mov r1 0
sub r1 r1 r0
mov r2 MateNear
cmps r2 r1 r2
skipgt r2
jmp printInfoCp
mov r0 infoScoreMateStr
call puts0
mov r0 '-'
call putc0
mov r0 rootBestScore
load16 r1 r0
mov r0 Mate
add r0 r0 r1
mov r1 1
shr r0 r0 r1
call putdec
jmp printInfoScoreDone
label printInfoCp
mov r0 infoScoreCpStr
call puts0
mov r0 rootBestScore
load16 r0 r0
call putdecsigned
label printInfoScoreDone
mov r0 infoNodesStr
call puts0
mov r0 nodes
call int32put0
mov r0 infoTimeStr
call puts0
mov r0 SyscallIdTimeMonotonic16ms
syscall
mov r1 searchStart
load16 r1 r1
sub r0 r0 r1
call putdec
mov r0 infoPvStr
call puts0
mov r0 rootBestMove
load16 r0 r0
call printMove
mov r0 '\n'
call putc0
ret

; evaluate() - returns r0=score from the side to move's point of view: the middle and end game scores blended
; by the phase, eg+(mg-eg)*phase/24 (phase capped at 24). The product is done on the magnitude of mg-eg
; (as mul and div are unsigned), capped at 2730 so that it fits in 16 bits. Preserves r1-r4.
label evaluate
push16 r1
push16 r2
mov r0 scoreMg
load16 r0 r0
mov r1 scoreEg
load16 r1 r1
sub r0 r0 r1 ; d=mg-eg
mov r2 phase
load8 r2 r2
mov r5 24
cmp r5 r2 r5
skiple r5
mov r2 24
mov r5 0
cmps r5 r0 r5
skipge r5
jmp evaluateNegative
mov r5 2730
cmp r5 r0 r5
skiple r5
mov r0 2730
mul r0 r0 r2
mov r5 24
div r0 r0 r5
add r0 r1 r0
jmp evaluateSide
label evaluateNegative
mov r5 0
sub r0 r5 r0
mov r5 2730
cmp r5 r0 r5
skiple r5
mov r0 2730
mul r0 r0 r2
mov r5 24
div r0 r0 r5
sub r0 r1 r0
label evaluateSide
pop16 r2
pop16 r1
mov r5 stm
load8 r5 r5
cmp r5 r5 r5
skipeqz r5
jmp evaluateBlack
mov r5 EvalTempo
add r0 r0 r5
ret
label evaluateBlack
mov r5 0
sub r0 r5 r0
mov r5 EvalTempo
add r0 r0 r5
ret

; nodeTick() - counts a node, and sets stopFlag when out of time. Preserves r0-r4.
label nodeTick
push16 r0
push16 r1
; stack high water mark (RAM use)
mov r0 ramMax
load16 r1 r0
cmp r1 r6 r1
skiple r1
store16 r0 r6
call nodesInc
mov r0 tickCount
load8 r1 r0
dec r1
store8 r0 r1
cmp r1 r1 r1
skipeqz r1
jmp nodeTickDone
mov r1 TickInterval
store8 r0 r1
; node limit: stop once nodes>=nodeLimit (both 32 bit, big endian)
mov r0 nodeLimit
load16 r1 r0
inc2 r0
load16 r0 r0
or r0 r0 r1
cmp r0 r0 r0
skipneqz r0
jmp nodeTickTime ; no limit
push16 r2
mov r0 nodes
load16 r0 r0
mov r1 nodeLimit
load16 r1 r1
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
mov r0 timeLimit
load16 r1 r0
cmp r0 r1 r1
skipneqz r0
jmp nodeTickDone
push16 r2
mov r0 SyscallIdTimeMonotonic16ms
syscall
mov r2 searchStart
load16 r2 r2
sub r0 r0 r2
pop16 r2
cmp r0 r0 r1
skipge r0
jmp nodeTickDone
mov r0 stopFlag
mov r1 1
store8 r0 r1
label nodeTickDone
pop16 r1
pop16 r0
ret

; pickBest(r0=cursor, r1=end) - swaps the best capture (MVV-LVA) in [cursor,end) to cursor
label pickBest
mov r5 pbEnd
store16 r5 r1
mov r5 pbCur
store16 r5 r0
mov r2 r0
mov r3 0
label pickBestLoop
load16 r4 r0
mov r5 119
and r1 r4 r5
mov r5 BoardBase
or r1 r1 r5
load8 r1 r1
mov r5 pieceRankTable
add r1 r1 r5
load8 r1 r1
mov r5 4
shl r1 r1 r5
mov r5 8
shr r4 r4 r5
mov r5 119
and r4 r4 r5
mov r5 BoardBase
or r4 r4 r5
load8 r4 r4
mov r5 pieceRankTable
add r4 r4 r5
load8 r4 r4
sub r1 r1 r4
cmp r5 r1 r3
skipgt r5
jmp pickBestNext
mov r3 r1
mov r2 r0
label pickBestNext
inc2 r0
mov r5 pbEnd
load16 r5 r5
cmp r5 r0 r5
skipge r5
jmp pickBestLoop
mov r5 pbCur
load16 r5 r5
load16 r0 r5
load16 r1 r2
store16 r5 r1
store16 r2 r0
ret

; qsearch(r0=alpha, r1=beta) - returns r0=score: captures only, with the static evaluation as a lower bound
; ("stand pat"). It builds the same frame as search, with stage 2 (captures only), then shares search's move
; loop.
label qsearch
call nodeTick
push16 r0
call evaluate
mov r2 r0
pop16 r0
cmps r3 r2 r1
skiplt r3
jmp qsearchStandPat ; eval>=beta
cmps r3 r2 r0
skiple r3
mov r0 r2 ; alpha=max(alpha, eval)
mov r5 ply
load8 r5 r5
mov r3 MaxPly
cmp r3 r5 r3
skiplt r3
jmp qsearchStandPat
mov r3 ramLimit
load16 r3 r3
cmp r3 r6 r3
skiplt r3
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
mov r3 hashKey
load16 r3 r3
push16 r3 ; hash key
push16 r2 ; eval
mov r4 fp
load16 r4 r4
mov r5 r4
inc12 r5
store16 r5 r6
call genCaps
mov r4 fp
load16 r4 r4
inc14 r4
store16 r4 r6
jmp searchNext
label qsearchStandPat
mov r0 r2
ret

; search(r0=alpha, r1=beta, r2=depth) - returns r0=score (fail soft)
;
; Depth 0 goes to qsearch. Otherwise: push the frame, return 0 for a repetition, extend by a ply when in check,
; then loop over the moves in stages (captures best first, then quiet moves). For each move: make it, skip it
; if it left our king attacked, search the child with the window negated, take it back, and update
; best/alpha, returning at once on a beta cutoff. With no legal moves it's mate (-Mate+ply) or stalemate (0).
label search
mov r3 0
cmps r3 r2 r3
skipgt r3
jmp searchLeaf
mov r3 ramLimit
load16 r3 r3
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
mov r1 hashKey
load16 r1 r1
push16 r1 ; hash key
; a repeated position is a draw
mov r4 fp
load16 r4 r4
load16 r4 r4 ; the parent's frame
push16 r0
call repetition
cmp r1 r0 r0
pop16 r0
skipeqz r1
jmp searchReturnZero
cmp r1 r0 r0
skipneqz r1
jmp searchNoExtension
; check extension
mov r4 fp
load16 r4 r4
inc6 r4
load16 r1 r4
inc r1
store16 r4 r1
label searchNoExtension
call evaluate
push16 r0 ; eval
; Pruning, when not in check (r0=eval, r4=frame):
mov r4 fp
load16 r4 r4
mov r5 r4
inc18 r5
load16 r1 r5 ; in check
cmp r1 r1 r1
skipeqz r1
jmp searchGen
mov r5 r4
inc4 r5
load16 r1 r5 ; beta
mov r3 MateNear
cmps r3 r1 r3
skiplt r3
jmp searchGen ; no pruning near mate scores
inc2 r5
load16 r2 r5 ; depth
; reverse futility (static null move): at depth 1-3, if eval-RfpMargin*depth>=beta, assume a cutoff
mov r3 3
cmps r3 r2 r3
skiple r3
jmp searchNull
mov r3 RfpMargin
mul r3 r3 r2
sub r3 r0 r3
cmps r5 r3 r1
skipge r5
jmp searchNull
mov r0 r3
jmp searchReturn
; null move: at depth>=2, if eval>=beta, let the opponent move twice; if that still fails high (searched
; R=2 plies shallower, 3 from depth 7), cut off. Not after another null move (the parent's stage is 3), nor
; with too little material.
label searchNull
mov r3 2
cmps r3 r2 r3
skipge r3
jmp searchGen
cmps r3 r0 r1
skipge r3
jmp searchGen
mov r3 phase
load8 r3 r3
mov r5 NullMinPhase
cmp r3 r3 r5
skipge r3
jmp searchGen
load16 r3 r4 ; parent's frame
cmp r5 r3 r3
skipneqz r5
jmp searchNullOk ; (the root has no frame)
inc16 r3
load16 r3 r3
mov r5 3
cmp r3 r3 r5
skipneq r3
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
mov r5 1
xor r3 r3 r5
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
; child: search(-beta, -beta+1, depth-1-R)
mov r0 0
sub r0 r0 r1 ; -beta
mov r1 r0
inc r1
dec3 r2
mov r3 4
cmps r3 r2 r3
skiplt r3 ; R=3 when depth-3>=4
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
mov r5 1
xor r1 r1 r5
store8 r0 r1
call stateRestore ; (keeps r3)
mov r4 fp
load16 r4 r4
mov r5 r4
inc16 r5
mov r0 0
store16 r5 r0 ; stage 0 again
mov r0 stopFlag
load8 r0 r0
cmp r0 r0 r0
skipeqz r0
jmp searchReturnZero
mov r5 r4
inc4 r5
load16 r1 r5 ; beta
cmps r0 r3 r1
skipge r0
jmp searchGen
mov r0 r3 ; fail high (don't return an unproven mate score)
mov r5 MateNear
cmps r5 r0 r5
skiplt r5
mov r0 r1
jmp searchReturn
label searchGen
mov r4 fp
load16 r4 r4
mov r5 r4
inc12 r5
store16 r5 r6
call genCaps
mov r4 fp
load16 r4 r4
inc14 r4
store16 r4 r6
; The move loop: take the next move from [cursor,end) (for captures, first swapping the best remaining one to
; the cursor), and when the stage's moves run out, go to searchStageEnd.
label searchNext
mov r4 fp
load16 r4 r4
mov r5 r4
inc12 r5
load16 r0 r5 ; cursor
inc2 r5
load16 r1 r5 ; end
cmp r2 r0 r1
skiplt r2
jmp searchStageEnd
inc2 r5
load16 r2 r5 ; stage
mov r3 1
cmp r3 r2 r3
skipeq r3
call pickBest
label searchTake
mov r4 fp
load16 r4 r4
mov r5 r4
inc12 r5
load16 r1 r5
load16 r0 r1
inc2 r1
store16 r5 r1
; Delta pruning in qsearch: if even winning the victim (plus DeltaMargin) can't lift the eval to alpha, skip
; the move, and the rest too, as they come in MVV order (but not promotions, which gain more)
mov r5 r4
inc16 r5
load16 r2 r5 ; stage
mov r3 2
cmp r2 r2 r3
skipeq r2
jmp searchTakeMove
mov r2 FlagPromo
and r2 r0 r2
mov r3 FlagPromo
cmp r2 r2 r3
skipneq r2
jmp searchTakeMove
mov r2 119
and r2 r0 r2
mov r3 BoardBase
or r2 r2 r3
load8 r2 r2 ; victim (Empty for en passant: counts as a pawn)
mov r3 pieceRankTable
add r2 r2 r3
load8 r2 r2
mov r3 DeltaPerRank
mul r2 r2 r3
mov r3 DeltaMargin
add r2 r2 r3
mov r5 r4
inc22 r5
load16 r3 r5 ; eval
add r2 r2 r3
mov r5 r4
inc2 r5
load16 r3 r5 ; alpha
cmps r3 r2 r3
skipgt r3
jmp searchStageEnd ; eval+victim+margin<=alpha
label searchTakeMove
push16 r0
call stateSave
; moves from qsearch nodes don't need the hash key kept up to date
mov r5 r4
inc16 r5
load16 r1 r5 ; stage
mov r2 2
cmp r1 r1 r2
mov r2 0
skipneq r1
mov r2 1
mov r1 hashOff
store8 r1 r2
mov r0 r6
dec12 r0
load16 r0 r0 ; the move again
call makeMove
push16 r0
call moverInCheckFast
cmp r0 r0 r0
skipeqz r0
jmp searchIllegal
mov r4 fp
load16 r4 r4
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
mov r2 1
cmp r2 r1 r2
skipeq r2
jmp searchNoReduce
inc2 r5
load16 r1 r5 ; in check
cmp r2 r1 r1
skipeqz r2
jmp searchNoReduce
mov r5 r4
inc6 r5
load16 r1 r5 ; depth
mov r2 3
cmps r2 r1 r2
skipge r2
jmp searchNoReduce
mov r2 4
cmp r2 r0 r2 ; legal
skipge r2
jmp searchNoReduce
mov r3 1
mov r2 10
cmp r2 r0 r2
skiplt r2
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
cmp r3 r3 r3
skipeqz r3
jmp searchWindowFull
mov r0 r1
inc r0 ; null window: beta=alpha+1
label searchWindowFull
mov r3 0
sub r0 r3 r0
sub r1 r3 r1
call searchChild
; search again?
mov r4 fp
load16 r4 r4
mov r5 r4
inc2 r5
load16 r1 r5 ; alpha
cmps r2 r0 r1
skipgt r2
jmp searchChildDone ; score<=alpha
mov r5 r6
dec2 r5
load16 r3 r5 ; R
cmp r2 r3 r3
skipeqz r2
jmp searchResearch
call searchIsPvsMove
cmp r3 r3 r3
skipeqz r3
jmp searchChildDone ; it was a full window
mov r5 r4
inc4 r5
load16 r1 r5 ; beta
cmps r2 r0 r1
skiplt r2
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
; take back: [move] [state (5 words)] [undo] [child score]
mov r0 r6
dec16 r0
load16 r0 r0
mov r1 r6
dec4 r1
load16 r1 r1
call unmakeMove
pop16 r3 ; score
dec2 r6 ; undo
call stateRestore
dec2 r6 ; move
mov r5 stopFlag
load8 r5 r5
cmp r5 r5 r5
skipeqz r5
jmp searchReturnZero
mov r4 fp
load16 r4 r4
mov r5 r4
inc8 r5
load16 r0 r5 ; best
cmps r0 r3 r0
skipgt r0
jmp searchNext
store16 r5 r3
mov r5 r4
inc4 r5
load16 r0 r5 ; beta
cmps r0 r3 r0
skiplt r0
jmp searchCutoff
dec2 r5
load16 r0 r5 ; alpha
cmps r0 r3 r0
skipgt r0
jmp searchNext
store16 r5 r3
jmp searchNext
label searchCutoff
; a quiet move that cut off becomes the first killer for this ply (the old first becomes the second)
mov r5 r4
inc16 r5
load16 r0 r5 ; stage
mov r1 1
cmp r0 r0 r1
skipeq r0
jmp searchCutoffDone
mov r0 ply
load8 r0 r0
mov r1 KillerPlies
cmp r1 r0 r1
skiplt r1
jmp searchCutoffDone
mov r1 2
shl r0 r0 r1
mov r1 killers
add r0 r0 r1 ; &killers[ply][0]
mov r1 r4
inc12 r1
load16 r1 r1
dec2 r1
load16 r1 r1 ; the move (just before the cursor)
load16 r2 r0
cmp r5 r1 r2
skipneq r5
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
dec12 r0
load16 r0 r0
call unmakeMove
call stateRestore
dec2 r6
jmp searchNext
; End of a stage: after the captures (stage 0) generate the quiet moves over the captures' space (stage 1);
; after the quiet moves or the qsearch captures, finish.
label searchStageEnd
mov r4 fp
load16 r4 r4
mov r5 r4
inc16 r5
load16 r0 r5 ; stage
cmp r1 r0 r0
skipeqz r1
jmp searchDone
; Futility pruning: at depth 1, not in check, if eval+FutilityMargin<=alpha no quiet move is likely to
; reach alpha, so skip them. The result is then at most max(best, eval+margin), an upper bound (and with no
; legal captures it's not mate or stalemate: we haven't looked).
inc2 r5
load16 r0 r5 ; in check
cmp r1 r0 r0
skipeqz r1
jmp searchQuiets
mov r5 r4
inc6 r5
load16 r0 r5 ; depth
mov r1 1
cmp r1 r0 r1
skipeq r1
jmp searchQuiets
mov r5 r4
inc22 r5
load16 r0 r5 ; eval
mov r1 FutilityMargin
add r0 r0 r1
mov r5 r4
inc2 r5
load16 r1 r5 ; alpha
cmps r1 r0 r1
skiple r1
jmp searchQuiets
mov r5 r4
inc8 r5
load16 r1 r5 ; best
cmps r2 r0 r1
skiple r2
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
mov r1 inCheck
store8 r1 r0 ; (for castling)
mov r6 r4
inc24 r6
mov r5 r4
inc12 r5
store16 r5 r6
call genQuiets
mov r4 fp
load16 r4 r4
mov r5 r4
inc14 r5
store16 r5 r6
call killersFirst
jmp searchNext
; All moves searched: return the best score, or mate/stalemate if there were no legal moves
label searchDone
mov r4 fp
load16 r4 r4
mov r5 r4
inc10 r5
load16 r0 r5 ; legal
cmp r1 r0 r0
skipeqz r1
jmp searchReturnBest
inc8 r5
load16 r0 r5 ; in check
cmp r1 r0 r0
skipneqz r1
jmp searchReturnZero ; stalemate
mov r0 ply
load8 r0 r0
mov r1 NegMate
add r0 r1 r0
jmp searchReturn
label searchReturnBest
mov r5 r4
inc8 r5
load16 r0 r5
jmp searchReturn
; A leaf goes to qsearch, which doesn't look for repetitions, so check here for one after a quiet move from a
; full-width node (captures and moves from qsearch can't repeat a position, and qsearch nodes don't keep the
; hash key).
label searchLeaf
mov r4 fp
load16 r4 r4
cmp r5 r4 r4
skipneqz r5
jmp searchLeafRep ; a root move (the root has no frame)
mov r5 r4
inc16 r5
load16 r5 r5
mov r3 1
cmp r5 r5 r3
skipeq r5
jmp qsearch ; the parent's stage isn't quiet moves
label searchLeafRep
push16 r0
push16 r1
mov r1 hashKey
load16 r1 r1
call repetition
mov r2 r0
pop16 r1
pop16 r0
cmp r2 r2 r2
skipneqz r2
jmp qsearch
mov r0 0
ret

; repetition(r1=key, r4=the parent's frame) - returns r0=1 if the key matches a position 2, 4, 6... plies back
; (same side to move): first up the frames of this search, then, past the root, in the game history from the
; position command. Any repeat counts as a draw. Uses ply (this node's).
label repetition
mov r2 ply
load8 r2 r2
label repetitionFrames
dec2 r2
mov r3 0
cmps r3 r2 r3
skipgt r3
jmp repetitionHist
load16 r4 r4 ; 2 plies back
mov r5 r4
inc20 r5
load16 r5 r5
cmp r5 r5 r1
skipneq r5
jmp repetitionYes
load16 r4 r4
jmp repetitionFrames
label repetitionHist
mov r3 0
sub r2 r3 r2 ; index into histKeys
label repetitionHistLoop
mov r3 histCount
load8 r3 r3
cmp r3 r2 r3
skiplt r3
jmp repetitionNo
mov r3 histKeys
add r3 r3 r2
add r3 r3 r2
load16 r3 r3
cmp r3 r3 r1
skipneq r3
jmp repetitionYes
inc2 r2
jmp repetitionHistLoop
label repetitionNo
mov r0 0
ret
label repetitionYes
mov r0 1
ret

label searchReturnZero
mov r0 0
label searchReturn
mov r5 fp
load16 r4 r5
load16 r3 r4
store16 r5 r3
mov r6 r4
ret

; histReset() - the game history is just the current position
label histReset
mov r0 histCount
mov r1 0
store8 r0 r1
; fall through
; histPush() - adds the current position (hashKey) to the front of histKeys
label histPush
mov r0 histCount
load8 r1 r0
mov r2 HistMax
cmp r2 r1 r2
skipge r2
inc r1
store8 r0 r1
; shift up: histKeys[i]=histKeys[i-1] for i=count-1..1
mov r2 histKeys
add r2 r2 r1
add r2 r2 r1
dec2 r2
label histPushLoop
mov r3 histKeys
cmp r3 r2 r3
skipgt r3
jmp histPushStore
mov r3 r2
dec2 r3
load16 r3 r3
store16 r2 r3
dec2 r2
jmp histPushLoop
label histPushStore
mov r0 hashKey
load16 r0 r0
store16 r2 r0
ret

; killersFirst() - (r4=frame) moves this ply's killer moves, if they are among the quiet moves just generated
; in [cursor,end), to the front of them, the first killer first
label killersFirst
mov r0 ply
load8 r0 r0
mov r1 KillerPlies
cmp r1 r0 r1
skiplt r1
ret
mov r1 2
shl r0 r0 r1
mov r1 killers
add r0 r0 r1
push16 r0
load16 r3 r0
mov r1 r4
inc12 r1
load16 r1 r1 ; cursor
call killerToFront
pop16 r0
inc2 r0
load16 r3 r0
; fall through
; killerToFront(r1=position, r3=move, r4=frame) - if the move is in [position,end), swaps it with the move at
; position, and returns r1=position+2; else returns r1=position
label killerToFront
cmp r0 r3 r3
skipneqz r0
ret ; no killer
mov r2 r1
mov r5 r4
inc14 r5
load16 r5 r5 ; end
label killerToFrontLoop
cmp r0 r2 r5
skiplt r0
ret ; not found
load16 r0 r2
cmp r0 r0 r3
skipneq r0
jmp killerToFrontFound
inc2 r2
jmp killerToFrontLoop
label killerToFrontFound
load16 r0 r1
store16 r2 r0
store16 r1 r3
inc2 r1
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
cmp r3 r3 r5
skipneq r3
jmp searchIsPvsMoveNo
mov r5 r4
inc10 r5
load16 r3 r5 ; legal
mov r5 1
cmp r3 r3 r5
skipgt r3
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
mov r0 mkPiece
load8 r0 r0
mov r1 7
and r0 r0 r1
mov r1 6
cmp r0 r0 r1
skipneq r0
jmp moverInCheck ; king move
mov r0 mkMove
load16 r0 r0
skip3 r0
jmp moverInCheckFastNotSpecial
jmp moverInCheck
label moverInCheckFastNotSpecial
mov r1 fp
load16 r1 r1
inc18 r1
load16 r1 r1
cmp r1 r1 r1
skipeqz r1
jmp moverInCheck ; we were in check
; the mover's king square (stm has flipped: the mover is the other side)
mov r1 stm
load8 r1 r1
mov r2 bList
cmp r1 r1 r1
skipeqz r1
mov r2 wList
load8 r2 r2 ; king square (index 0)
mov r1 8
shr r0 r0 r1
mov r1 119
and r0 r0 r1 ; from
sub r0 r0 r2
mov r1 alignTable
add r0 r0 r1
mov r1 119
add r0 r0 r1
load8 r0 r0
cmp r0 r0 r0
skipeqz r0
jmp moverInCheck ; on a line with the king
mov r0 0
ret

; setRamLimit(r0=bytes) - sets ramLimit from the RamLimit option (clamped to RamMin-RamMax)
label setRamLimit
mov r1 RamMin
cmp r2 r0 r1
skipge r2
mov r0 r1
mov r1 RamMax
cmp r2 r0 r1
skiple r2
mov r0 r1
mov r1 32768
add r0 r0 r1
mov r1 RamListMax
sub r0 r0 r1
mov r1 ramLimit
store16 r1 r0
ret
