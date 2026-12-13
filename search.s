; search.s - alpha-beta (fail-soft negamax) with quiescence, iterative deepening at the root, time control,
; and the UCI 'go' command.
;
; Each search/qsearch call has a frame on the stack (fp points at it), followed by its move list (generated
; onto the stack), then per move the saved state while the child is searched:
;   frame: [old fp] [alpha] [beta] [depth] [best] [legal] [cursor] [end] [stage] [in check] [hash key]
;   per move: [move] [castle] [epSq] [score] [hash key] [undo] ([child score])
; Repetitions: a node whose key matches the position 2, 4... plies earlier (found through the frames, then in
; histKeys for positions before the root) scores 0.
; Stage 0 = captures (picked best first by MVV-LVA), 1 = quiet moves (in generated order), 2 = quiescence
; captures (no quiet stage follows).

const Inf 32000
const NegInf 33536 ; -32000
const Mate 30000
const NegMate 35536 ; -30000
const MateNear 29800 ; scores beyond this are mates
const MaxPly 40
; The stack may not grow past RamLimit+RamListMax (a node's frame, move list and child call): /tmp is 2.5 KB shared by
; all processes, and the shell and init take ~650 bytes of it. Nodes beyond the limit return their static eval.
const RamListMax 200
const RamLimit 34068 ; 0x8000+1500-RamListMax, i.e. at most ~1.5 KB of RAM
const MaxDepth 40
const TickInterval 64 ; check the time every this many nodes

const FAlpha 2
const FrameSize 22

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
aw ramMax 1 ; highest stack pointer seen in the search
aw goNum 2 ; 32 bit
aw goTime 2 ; 32 bit: our clock
aw goInc 1
aw goMovesToGo 1
aw goMoveTime 1

db goWordDepth 'depth',0
db goWordMoveTime 'movetime',0
db goWordWtime 'wtime',0
db goWordBtime 'btime',0
db goWordWinc 'winc',0
db goWordBinc 'binc',0
db goWordMovesToGo 'movestogo',0
db infoDepthStr 'info depth ',0
db infoScoreCpStr ' score cp ',0
db infoScoreMateStr ' score mate ',0
db infoNodesStr ' nodes ',0
db infoTimeStr ' time ',0
db infoPvStr ' pv ',0
db bestMoveStr 'bestmove ',0
db noMoveStr '0000',0
db infoRamStr 'info string ram ',0

; goCommand(r0=arguments)
label goCommand
; defaults
mov r1 depthLimit
mov r2 MaxDepth
store8 r1 r2
mov r1 0
mov r2 goTime
store16 r2 r1
inc2 r2
store16 r2 r1
mov r2 goInc
store16 r2 r1
mov r2 goMovesToGo
store16 r2 r1
mov r2 goMoveTime
store16 r2 r1
label goParseLoop
call skipSpaces
load8 r1 r0
cmp r1 r1 r1
skipneqz r1
jmp goParseDone
push16 r0
mov r1 goWordDepth
call matchWord
cmp r1 r0 r0
skipneqz r1
jmp goParseNotDepth
dec2 r6
call goNumber
mov r2 depthLimit
store8 r2 r1
jmp goParseLoop
label goParseNotDepth
pop16 r0
push16 r0
mov r1 goWordMoveTime
call matchWord
cmp r1 r0 r0
skipneqz r1
jmp goParseNotMoveTime
dec2 r6
call goNumber
mov r2 goMoveTime
store16 r2 r1
jmp goParseLoop
label goParseNotMoveTime
pop16 r0
push16 r0
mov r1 goWordWtime
call matchWord
mov r2 0 ; colour the word is for
cmp r1 r0 r0
skipeqz r1
jmp goParseTime
pop16 r0
push16 r0
mov r1 goWordBtime
call matchWord
mov r2 1
cmp r1 r0 r0
skipeqz r1
jmp goParseTime
pop16 r0
push16 r0
mov r1 goWordWinc
call matchWord
mov r2 0
cmp r1 r0 r0
skipeqz r1
jmp goParseInc
pop16 r0
push16 r0
mov r1 goWordBinc
call matchWord
mov r2 1
cmp r1 r0 r0
skipeqz r1
jmp goParseInc
pop16 r0
push16 r0
mov r1 goWordMovesToGo
call matchWord
cmp r1 r0 r0
skipneqz r1
jmp goParseSkipWord
dec2 r6
call goNumber
mov r2 goMovesToGo
store16 r2 r1
jmp goParseLoop
label goParseSkipWord ; unknown word (e.g. infinite): skip it
pop16 r0
label goParseSkipWordLoop
load8 r1 r0
mov r2 ' '
cmp r2 r1 r2
skipgt r2
jmp goParseLoop
inc r0
jmp goParseSkipWordLoop
label goParseTime
dec2 r6
call goIsOurs
push16 r1
call goNumber
pop16 r2
cmp r2 r2 r2
skipneqz r2
jmp goParseLoop
; ours: keep the 32 bit value
mov r1 goNum
load16 r2 r1
mov r3 goTime
store16 r3 r2
inc2 r1
load16 r2 r1
inc2 r3
store16 r3 r2
jmp goParseLoop
label goParseInc
dec2 r6
call goIsOurs
push16 r1
call goNumber
pop16 r2
cmp r2 r2 r2
skipneqz r2
jmp goParseLoop
mov r2 goInc
store16 r2 r1
jmp goParseLoop

; goIsOurs(r2=colour) - returns r1=1 if colour is the side to move (preserves r0)
label goIsOurs
mov r1 stm
load8 r1 r1
cmp r1 r1 r2
skipeq r1
jmp goIsOursNo
mov r1 1
ret
label goIsOursNo
mov r1 0
ret

; goNumber(r0=str) - parses a decimal number into goNum (32 bit), returns r0=pointer after it, r1=value
; saturated to 16 bits
label goNumber
push16 r0
mov r0 goNum
mov r1 0
store16 r0 r1
inc2 r0
store16 r0 r1
pop16 r0
label goNumberLoop
load8 r1 r0
mov r2 '0'
sub r1 r1 r2
mov r2 10
cmp r2 r1 r2
skiplt r2
jmp goNumberEnd
inc r0
push16 r0
push16 r1
mov r0 goNum
mov r1 10
call int32mul16
pop16 r1
mov r0 goNum
call int32add16
pop16 r0
jmp goNumberLoop
label goNumberEnd
mov r2 goNum
load16 r1 r2
cmp r1 r1 r1
skipneqz r1
jmp goNumberSmall
mov r1 65535
ret
label goNumberSmall
inc2 r2
load16 r1 r2
ret

label goParseDone
; time limit
mov r0 goMoveTime
load16 r0 r0
cmp r1 r0 r0
skipneqz r1
jmp goNoMoveTime
mov r1 timeLimit
store16 r1 r0
jmp goTimeDone
label goNoMoveTime
mov r0 goTime
load16 r1 r0
inc2 r0
load16 r2 r0
or r1 r1 r2
cmp r1 r1 r1
skipneqz r1
jmp goNoClock
; budget=time/movestogo (default 25)+inc*3/4, at most half the time left and 60 s
mov r0 goTime
load16 r0 r0
push16 r0 ; time is over 65.5 s if non-zero
mov r0 goTime
inc2 r0
load16 r0 r0
mov r1 1
shr r0 r0 r1
push16 r0 ; half the low word
mov r1 goMovesToGo
load16 r1 r1
cmp r2 r1 r1
skipneqz r2
mov r1 25
mov r0 goTime
call int32div16
mov r0 goTime
load16 r1 r0
inc2 r0
load16 r0 r0
cmp r1 r1 r1
skipeqz r1
mov r0 65535
mov r1 goInc
load16 r1 r1
mov r2 2
shr r2 r1 r2
sub r1 r1 r2
add r0 r0 r1
cmp r2 r0 r1
skipge r2
mov r0 65535 ; overflowed
pop16 r1 ; half
pop16 r2 ; high word
cmp r2 r2 r2
skipeqz r2
jmp goBudgetCapped
cmp r2 r0 r1
skiple r2
mov r0 r1
label goBudgetCapped
mov r1 60000
cmp r2 r0 r1
skiple r2
mov r0 r1
cmp r1 r0 r0
skipneqz r1
mov r0 1
mov r1 timeLimit
store16 r1 r0
jmp goTimeDone
label goNoClock
mov r0 timeLimit
mov r1 0
store16 r0 r1
label goTimeDone
call rootSearch
ret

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
; root moves: generate, then keep the legal ones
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
dec12 r0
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
; iterative deepening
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
mov r0 r4
call makeMove
push16 r0
mov r0 ply
mov r1 1
store8 r0 r1
; score=-search(-Inf, -alpha, depth-1)
mov r0 rootAlpha
load16 r1 r0
mov r0 0
sub r1 r0 r1
mov r0 NegInf
mov r2 rootDepth
load8 r2 r2
dec r2
call search
mov r1 0
sub r0 r1 r0
mov r1 ply
mov r2 0
store8 r1 r2
pop16 r1 ; undo
push16 r0 ; score
mov r0 r6
dec12 r0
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

; evaluate() - returns r0=score from the side to move's point of view. Only uses r0 and r5.
label evaluate
mov r0 score
load16 r0 r0
mov r5 stm
load8 r5 r5
cmp r5 r5 r5
skipneqz r5
ret
mov r5 0
sub r0 r5 r0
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
label qsearch
call nodeTick
push16 r0
push16 r1
call evaluate
mov r2 r0
pop16 r1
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
mov r3 RamLimit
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
mov r3 0
push16 r3 ; in check
mov r3 hashKey
load16 r3 r3
push16 r3 ; hash key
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
label search
mov r3 0
cmps r3 r2 r3
skipgt r3
jmp qsearch
mov r3 RamLimit
cmp r3 r6 r3
skiplt r3
jmp qsearch ; out of RAM for more full-width plies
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
; repetition?
mov r4 fp
load16 r4 r4
mov r2 ply
load8 r2 r2
label searchRepFrames
dec2 r2
mov r3 0
cmps r3 r2 r3
skipgt r3
jmp searchRepHist
load16 r4 r4
load16 r4 r4
mov r5 r4
inc20 r5
load16 r5 r5
cmp r5 r5 r1
skipneq r5
jmp searchReturnZero
jmp searchRepFrames
label searchRepHist
mov r3 0
sub r2 r3 r2 ; index into histKeys
label searchRepHistLoop
mov r3 histCount
load8 r3 r3
cmp r3 r2 r3
skiplt r3
jmp searchRepDone
mov r3 histKeys
add r3 r3 r2
add r3 r3 r2
load16 r3 r3
cmp r3 r3 r1
skipneq r3
jmp searchReturnZero
inc2 r2
jmp searchRepHistLoop
label searchRepDone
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
push16 r0
call stateSave
call makeMove
push16 r0
call moverInCheck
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
; child: search(-beta, -alpha, depth-1)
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
push16 r0
; take back: [move] [castle] [epSq] [score] [undo] [child score]
mov r0 r6
dec14 r0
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
mov r0 r3
jmp searchReturn
label searchIllegal
pop16 r1
mov r0 r6
dec10 r0
load16 r0 r0
call unmakeMove
call stateRestore
dec2 r6
jmp searchNext
label searchStageEnd
mov r4 fp
load16 r4 r4
mov r5 r4
inc16 r5
load16 r0 r5 ; stage
cmp r1 r0 r0
skipeqz r1
jmp searchDone
; quiet moves next
mov r0 1
store16 r5 r0
inc2 r5
load16 r0 r5
mov r1 inCheck
store8 r1 r0
mov r6 r4
inc22 r6
mov r5 r4
inc12 r5
store16 r5 r6
call genQuiets
mov r4 fp
load16 r4 r4
inc14 r4
store16 r4 r6
jmp searchNext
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
