; go.s - the UCI 'go' command's arguments: sets the depth, node and time limits for the search (UCI front end)

aw goNum 2 ; 32 bit
aw goTime 2 ; 32 bit: our clock
aw goHalf 1 ; half the time left (65535 if that's more), the cap on the time limit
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
db goWordNodes 'nodes',0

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
store16 goInc r1
store16 goMovesToGo r1
store16 goMoveTime r1
mov r2 nodeLimit
store16 r2 r1
inc2 r2
store16 r2 r1
label goParseLoop
call skipSpaces
load8 r1 r0
skipneq r1 0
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
mov r1 goWordNodes
call matchWord
skipneq r0 0
jmp goParseNotNodes
dec2 r6
call goNumber
mov r1 goNum
load16 r2 r1
mov r3 nodeLimit
store16 r3 r2
inc2 r1
load16 r2 r1
inc2 r3
store16 r3 r2
jmp goParseLoop
label goParseNotNodes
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
load8 r1 stm
skipeq r1 r2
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
sub r1 r1 '0'
skiplt r1 10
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
skipneq r1 0
jmp goNumberSmall
mov r1 65535
ret
label goNumberSmall
inc2 r2
load16 r1 r2
ret

label goParseDone
; time limit
load16 r0 goMoveTime
skipneq r0 0
jmp goNoMoveTime
store16 timeLimit r0
store16 softLimit r0 ; (a fixed time per move: no point saving any)
jmp goTimeDone
label goNoMoveTime
mov r0 goTime
load16 r1 r0
inc2 r0
load16 r2 r0
or r1 r1 r2
skipneq r1 0
jmp goNoClock
; budget=time/movestogo (default 25)+inc*15/8, at most half the time left and 60 s. These and the limits below were
; tuned with SPSA at 180+2 in tools/csim (see the README)
load16 r0 goTime
push16 r0 ; time is over 65.5 s if non-zero
mov r0 goTime
inc2 r0
load16 r0 r0
shr r0 r0 1
push16 r0 ; half the low word
load16 r1 goMovesToGo
skipneq r1 0
mov r1 25
mov r0 goTime
call int32div16
mov r0 goTime
load16 r1 r0
inc2 r0
load16 r0 r0
skipeq r1 0
mov r0 65535
load16 r1 goInc
mov r2 30000 ; (more would overflow, and the budget is at most 60 s)
skiple r1 r2
mov r1 r2
shr r2 r1 3
shl r1 r1 1
sub r1 r1 r2
add r0 r0 r1
skipge r0 r1
mov r0 65535 ; overflowed
pop16 r1 ; half
pop16 r2 ; high word
skipeq r2 0
mov r1 65535 ; over 65.5 s left: no cap from it
store16 goHalf r1
skiple r0 r1
mov r0 r1
mov r1 60000
skiple r0 r1
mov r0 r1
skipneq r0 0
mov r0 1
; soft limit: two fifths of it. Iterations each take several times the last, so one started later would seldom
; finish: the time is better saved for later moves.
div r1 r0 5
shl r1 r1 1
store16 softLimit r1
; hard limit: 4.5 times it, at most 60 s (the search's clock is 16 bit ms) and half the time left: an iteration
; started before the soft limit can run on to finish
mov r1 60000
mov r2 13333 ; 60000/4.5
skiplt r0 r2
jmp goHardLimit
shl r1 r0 2
shr r2 r0 1
add r1 r1 r2
label goHardLimit
mov r0 r1
load16 r1 goHalf
skiple r0 r1
mov r0 r1
store16 timeLimit r0
jmp goTimeDone
label goNoClock
mov r0 timeLimit
mov r1 0
store16 r0 r1
label goTimeDone
ret

