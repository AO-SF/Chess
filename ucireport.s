; ucireport.s - the UCI front end's reports of the search (see rootSearch): info lines and bestmove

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

label reportBook
mov r0 infoBookStr
jmp puts0

label reportIteration
jmp printInfo

; the totals, the RAM used and bestmove
label reportFinished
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
jmp reportFinishedNoMove
call printMove
jmp reportFinishedEnd
label reportFinishedNoMove
mov r0 noMoveStr
call puts0
label reportFinishedEnd
mov r0 '\n'
call putc0
ret

; pollHook() - nothing to poll: UCI commands are only read between searches
label pollHook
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
