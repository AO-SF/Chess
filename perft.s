; perft.s - move generation test: counts leaf nodes, printing the count below each root move ("divide")

db perftNodesStr '\nNodes searched: ',0
db perftTimeStr '\nTime ms: ',0
db perftSepStr ': ',0

aw perftTotal 2 ; 32 bit
aw perftTime 2 ; 32 bit
aw perftTimeEnd 2 ; 32 bit
aw perftDepth 1
aw perftCur 1
aw perftEnd 1
aw perftStart 1
aw perftTmp 1

; perftCommand(r0=depth) - prints each legal move with its leaf count at depth, the total and the time taken
label perftCommand
mov r1 perftDepth
store16 r1 r0
mov r0 SyscallIdTimeMonotonic32ms
mov r1 perftTime
syscall
mov r0 perftTotal
mov r1 0
store16 r0 r1
inc2 r0
store16 r0 r1
call sideInCheck
mov r1 inCheck
store8 r1 r0
mov r0 perftStart
store16 r0 r6
mov r0 perftCur
store16 r0 r6
call genCaps
call genQuiets
mov r0 perftEnd
store16 r0 r6
label perftRootLoop
mov r0 perftCur
load16 r2 r0
mov r1 perftEnd
load16 r1 r1
cmp r1 r2 r1
skiplt r1
jmp perftRootDone
load16 r4 r2
inc2 r2
store16 r0 r2
push16 r4 ; move
call stateSave
mov r0 r4
call makeMove
push16 r0 ; undo
call moverInCheck
cmp r0 r0 r0
skipeqz r0
jmp perftRootUndo
; nodes=1 or perft(depth-1)
mov r0 nodes
mov r1 0
store16 r0 r1
inc2 r0
store16 r0 r1
mov r0 perftDepth
load16 r0 r0
dec r0
cmp r1 r0 r0
skipeqz r1
jmp perftRootRecurse
call nodesInc
jmp perftRootPrint
label perftRootRecurse
call perft
label perftRootPrint
mov r0 r6
dec12 r0
load16 r0 r0
call printMove
mov r0 perftSepStr
call puts0
mov r0 nodes
call int32put0
mov r0 '\n'
call putc0
; total+=nodes
mov r0 perftTotal
inc2 r0
load16 r1 r0
mov r2 nodes
inc2 r2
load16 r2 r2
add r3 r1 r2
store16 r0 r3
cmp r1 r3 r1
mov r4 0
skipge r1
mov r4 1 ; carry
dec2 r0
load16 r1 r0
add r1 r1 r4
mov r2 nodes
load16 r2 r2
add r1 r1 r2
store16 r0 r1
label perftRootUndo
pop16 r1
mov r0 r6
dec10 r0
load16 r0 r0
call unmakeMove
call stateRestore
dec2 r6 ; move
jmp perftRootLoop
label perftRootDone
mov r0 perftStart
load16 r6 r0
mov r0 SyscallIdTimeMonotonic32ms
mov r1 perftTimeEnd
syscall
mov r0 perftNodesStr
call puts0
mov r0 perftTotal
call int32put0
mov r0 perftTimeStr
call puts0
; time=end-start (32 bit)
mov r0 perftTimeEnd
inc2 r0
load16 r1 r0
mov r2 perftTime
inc2 r2
load16 r3 r2
sub r4 r1 r3
store16 r2 r4
cmp r4 r1 r3
mov r5 0
skipge r4
mov r5 1 ; borrow
dec2 r0
load16 r1 r0
dec2 r2
load16 r3 r2
sub r1 r1 r3
sub r1 r1 r5
store16 r2 r1
mov r0 perftTime
call int32put0
mov r0 '\n'
call putc0
ret

; stateSave() - pushes castle, epSq, score and hashKey (as words) for stateRestore. Preserves r0, r2-r4.
label stateSave
pop16 r5 ; return address
mov r1 castle
load8 r1 r1
push16 r1
mov r1 epSq
load16 r1 r1
push16 r1
mov r1 score
load16 r1 r1
push16 r1
mov r1 hashKey
load16 r1 r1
push16 r1
mov r7 r5

; stateRestore() - pops the state pushed by stateSave. Preserves r2-r4.
label stateRestore
pop16 r5 ; return address
pop16 r0
mov r1 hashKey
store16 r1 r0
pop16 r0
mov r1 score
store16 r1 r0
pop16 r0
mov r1 epSq
store16 r1 r0
pop16 r0
mov r1 castle
store8 r1 r0
mov r7 r5

; nodesInc() - nodes++ (32 bit)
label nodesInc
mov r0 nodes
inc2 r0
load16 r1 r0
inc r1
store16 r0 r1
cmp r1 r1 r1
skipeqz r1
ret
dec2 r0
load16 r1 r0
inc r1
store16 r0 r1
ret

; perft(r0=depth, at least 1) - adds the number of leaves at depth to nodes
; Stack: [depth] [moves...] [list start] then per move [cursor] [end] [depth] [move] [castle] [epSq] [score] [hash] [undo]
label perft
push16 r0
call sideInCheck
mov r1 inCheck
store8 r1 r0
mov r0 perftTmp
store16 r0 r6
call genCaps
call genQuiets
mov r0 perftTmp
load16 r2 r0 ; cursor
mov r3 r6 ; end, which is also where the list start is saved
push16 r2
mov r4 r2
dec2 r4
load16 r4 r4 ; depth
label perftLoop
cmp r0 r2 r3
skiplt r0
jmp perftDone
load16 r0 r2
inc2 r2
push16 r2
push16 r3
push16 r4
push16 r0
call stateSave
call makeMove
push16 r0
call moverInCheck
cmp r0 r0 r0
skipeqz r0
jmp perftUndo
mov r0 r6
dec14 r0
load16 r0 r0
dec r0
cmp r1 r0 r0
skipeqz r1
jmp perftRecurse
call nodesInc
jmp perftUndo
label perftRecurse
call perft
label perftUndo
pop16 r1
mov r0 r6
dec10 r0
load16 r0 r0
call unmakeMove
call stateRestore
dec2 r6 ; move
pop16 r4
pop16 r3
pop16 r2
jmp perftLoop
label perftDone
load16 r6 r3
dec2 r6
ret
