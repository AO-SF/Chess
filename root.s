; root.s - the search's root: iterative deepening over the root moves, the info and bestmove output, and
; the RAM limit for the search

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
aw timeLimit 1 ; ms, 0 for none: the search stops there
aw softLimit 1 ; ms: no new iteration starts after this (set with timeLimit)
aw searchStart 1 ; ms (16 bit monotonic time)
ab depthLimit 1
aw rootStart 1
aw rootEnd 1
aw rootCur 1
ab rootDepth 1
aw rootAlpha 1
aw rootBestScore 1
aw rootBestPtr 1
aw rootBestMove 1

db infoDepthStr 'info depth ',0
db infoScoreCpStr ' score cp ',0
db infoScoreMateStr ' score mate ',0
db infoBookStr 'info string book\n',0
db infoStr 'info',0
db infoNodesStr ' nodes ',0
db infoTimeStr ' time ',0
db infoPvStr ' pv ',0
db bestMoveStr 'bestmove ',0
db noMoveStr '0000',0
db infoRamStr 'info string ram ',0

; rootSearch() - iterative deepening; prints info lines and bestmove
label rootSearch
mov r0 0
call pvClear ; (row 0: no previous PV)
mov r0 SyscallIdTimeMonotonic16ms
syscall
store16 searchStart r0
mov r0 stopFlag
mov r1 0
store8 r0 r1
store8 ply r1
store16 fp r1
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
store16 ramMax r6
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
skipeq r2 0
jmp rootClearKillers
; Root moves: generate them all onto the stack, then compact the legal ones down to [rootStart,rootEnd).
; They stay there for the whole search, the best so far moved to the front after each iteration.
call sideInCheck
store8 inCheck r0
store16 rootStart r6
store16 rootCur r6
store16 rootEnd r6 ; write pointer for legal moves
call genCaps
call genQuiets
store16 rootAlpha r6 ; (temporarily) end of the generated moves
label rootFilterLoop
mov r0 rootCur
load16 r1 r0
load16 r2 rootAlpha
skiplt r1 r2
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
dec18 r0 ; the move, below the in check flag and the state
load16 r0 r0
call unmakeMove
pop16 r2 ; in check
call stateRestore
pop16 r0 ; move
skipeq r2 0
jmp rootFilterLoop
mov r1 rootEnd
load16 r2 r1
store16 r2 r0
inc2 r2
store16 r1 r2
jmp rootFilterLoop
label rootFilterDone
load16 r6 rootEnd
load16 r0 rootStart
skipneq r0 r6
jmp rootPrintBest ; no legal moves
load16 r1 r0
store16 rootBestMove r1
; the opening book, for searches with a time limit (not go depth/nodes/infinite, so tests and benchmarks search):
; its move is played if it's one of the legal moves (which also guards against another position with the same
; key). The legal moves carry the flags, so that one is played.
load16 r1 timeLimit
skipneq r1 0
jmp rootNoBook
call bookMove
skipneq r0 0
jmp rootNoBook
load16 r1 rootStart
label rootBookFind
skiplt r1 r6
jmp rootNoBook
load16 r2 r1
mov r3 30583 ; 0x7777: the move without its flags
and r3 r2 r3
skipneq r3 r0
jmp rootBookFound
inc2 r1
jmp rootBookFind
label rootBookFound
store16 rootBestMove r2
mov r0 infoBookStr
call puts0
jmp rootPrintBest
label rootNoBook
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
load8 r2 depthLimit
skiple r1 r2
jmp rootPrintBest
mov r0 NegInf
store16 rootAlpha r0
store16 rootBestScore r0
mov r0 0
store16 rootBestPtr r0
load16 r0 rootStart
store16 rootCur r0
label rootMoveLoop
mov r0 rootCur
load16 r1 r0
load16 r2 rootEnd
skiplt r1 r2
jmp rootDepthDone
load16 r4 r1
inc2 r1
store16 r0 r1
; the first move is the previous iteration's best, whose PV the search follows (followPv, see search.s)
load16 r2 rootStart
inc2 r2
cmp r2 r1 r2
mov r3 0
skipneq r2
mov r3 1
store8 followPv r3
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
load16 r1 rootAlpha
mov r0 0
sub r1 r0 r1
mov r0 NegInf
mov r2 Inf
skipneq r1 r2
jmp rootFullWindow ; the first move (alpha still -Inf)
mov r0 r1
dec r0 ; null window
label rootFullWindow
load8 r2 rootDepth
dec r2
push16 r0
call search
pop16 r1
mov r2 NegInf
skipneq r1 r2
jmp rootSearched ; it was the full window
mov r1 0
sub r1 r1 r0 ; our score
load16 r2 rootAlpha
skipgts r1 r2
jmp rootSearched ; no better than alpha
load8 r2 stopFlag
skipeq r2 0
jmp rootSearched
load16 r1 rootAlpha
mov r0 0
sub r1 r0 r1
mov r0 NegInf
load8 r2 rootDepth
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
dec18 r0 ; the move, below the score and the state
load16 r0 r0
call unmakeMove
pop16 r3
call stateRestore
dec2 r6
load8 r0 stopFlag
skipeq r0 0
jmp rootDepthDone
mov r0 rootBestScore
load16 r1 r0
skipgts r3 r1
jmp rootMoveLoop
store16 r0 r3
load16 r0 rootCur
dec2 r0
store16 rootBestPtr r0
store16 rootAlpha r3
load16 r0 r6 ; the move (just popped)
call pvUpdate ; (ply is 0)
jmp rootMoveLoop
label rootDepthDone
; a move that finished searching with the best score so far (even if stopped part way)
load16 r0 rootBestPtr
skipneq r0 0
jmp rootPrintBest
load16 r1 r0
store16 rootBestMove r1
; move it to the front, for the next iteration
load16 r2 rootStart
load16 r3 r2
store16 r2 r1
store16 r0 r3
call printInfo
load8 r0 stopFlag
skipeq r0 0
jmp rootPrintBest
; stop on a mate score
load16 r0 rootBestScore
mov r1 MateNear
skiples r0 r1
jmp rootPrintBest
mov r1 0
sub r0 r1 r0
mov r1 MateNear
skiples r0 r1
jmp rootPrintBest
; don't start another iteration after the soft limit (see goCommand)
load16 r1 timeLimit
skipneq r1 0
jmp rootDepthLoop
mov r0 SyscallIdTimeMonotonic16ms
syscall
load16 r2 searchStart
sub r0 r0 r2
load16 r1 softLimit
skipge r0 r1
jmp rootDepthLoop
label rootPrintBest
load16 r6 rootStart
; info nodes N time T: the totals, as the search's last word (a bridge keeping a game clock reads the time)
mov r0 infoStr
call puts0
call printNodesTime
mov r0 '\n'
call putc0
; info string ram N (bytes of RAM used at most, from 0x8000)
mov r0 infoRamStr
call puts0
load16 r0 ramMax
mov r1 32768
sub r0 r0 r1
call putdec
mov r0 '\n'
call putc0
mov r0 bestMoveStr
call puts0
load16 r0 rootBestMove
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

; bookMove() - r0=a move from the opening book (book.s) for the position (hashKey), from<<8|to without flags, or
; 0 if there's none. With several, picks one by the clock's low bits. Clobbers r0-r5.
label bookMove
load16 r4 hashKey
; binary search for the first entry with key>=hashKey: in [r1,r2)
mov r1 0
mov r2 BookSize
label bookMoveSearch
skiplt r1 r2
jmp bookMoveFound
add r3 r1 r2
shr r3 r3 1
shl r5 r3 1
mov r0 bookKeys
add r5 r5 r0
load16 r5 r5
skiplt r5 r4
jmp bookMoveHigh
inc r3
mov r1 r3
jmp bookMoveSearch
label bookMoveHigh
mov r2 r3
jmp bookMoveSearch
; count the entries with the key: [r1,r2)
label bookMoveFound
mov r2 r1
label bookMoveCount
mov r5 BookSize
skiplt r2 r5
jmp bookMoveCounted
shl r5 r2 1
mov r0 bookKeys
add r5 r5 r0
load16 r5 r5
skipeq r5 r4
jmp bookMoveCounted
inc r2
jmp bookMoveCount
label bookMoveCounted
sub r2 r2 r1
mov r0 0
skipneq r2 0
ret
; entry r1+(time mod count)
push16 r1
push16 r2
mov r0 SyscallIdTimeMonotonic16ms
syscall
pop16 r2
pop16 r1
div r3 r0 r2
mul r3 r3 r2
sub r0 r0 r3
add r1 r1 r0
shl r1 r1 1
mov r0 bookMoves
add r1 r1 r0
load16 r0 r1
ret

; printNodesTime() - ' nodes N time T' (T: ms since the search started)
label printNodesTime
mov r0 infoNodesStr
call puts0
mov r0 nodes
call int32put0
mov r0 infoTimeStr
call puts0
mov r0 SyscallIdTimeMonotonic16ms
syscall
load16 r1 searchStart
sub r0 r0 r1
jmp putdec

; printInfo() - info depth D score cp S|mate N nodes N time T pv M
label printInfo
mov r0 infoDepthStr
call puts0
load8 r0 rootDepth
call putdec
load16 r0 rootBestScore
mov r1 MateNear
skipgts r0 r1
jmp printInfoNotMateWin
mov r0 infoScoreMateStr
call puts0
load16 r1 rootBestScore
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
load16 r1 rootBestScore
mov r0 Mate
add r0 r0 r1
mov r1 1
shr r0 r0 r1
call putdec
jmp printInfoScoreDone
label printInfoCp
mov r0 infoScoreCpStr
call puts0
load16 r0 rootBestScore
call putdecsigned
label printInfoScoreDone
call printNodesTime
mov r0 infoPvStr
call puts0
load16 r0 rootBestMove
call printMove
; then the rest of the principal variation (pvTable row 0, which starts with the best move)
mov r4 pvTable
mov r3 PvPlies
label printInfoPvLoop
dec r3
skipneq r3 0
jmp printInfoPvDone
inc2 r4
load16 r0 r4
skipneq r0 0
jmp printInfoPvDone
push16 r3
push16 r4
push16 r0
mov r0 ' '
call putc0
pop16 r0
call printMove
pop16 r4
pop16 r3
jmp printInfoPvLoop
label printInfoPvDone
mov r0 '\n'
call putc0
ret


; setRamLimit(r0=bytes) - sets ramLimit from the RamLimit option (clamped to RamMin-RamMax)
label setRamLimit
mov r1 RamMin
skipge r0 r1
mov r0 r1
mov r1 RamMax
cmp r2 r0 r1
skiple r2
mov r0 r1
mov r1 32768
add r0 r0 r1
sub r0 r0 RamListMax
mov r1 ramLimit
store16 r1 r0
ret
