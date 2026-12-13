; history.s - repetition detection: the game's recent positions (from the position command) and the search's
; own path, by 16 bit hash key

const HistMax 8
aw histKeys HistMax ; keys of the game's positions, newest (the root) first
ab histCount 1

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
