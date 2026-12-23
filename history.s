; history.s - repetition detection: the game's recent positions (from the position command) and the search's
; own path, by 16 bit hash key

const HistMax 32 ; (histKeys and histCount are in layout.s, after the board: there's no room before it)

; repetition(r1=key, r4=the parent's frame) - returns r0=1 if the key matches a position 2, 4, 6... plies back
; (same side to move): first up the frames of this search, then, past the root, in the game history from the
; position command. Any repeat counts as a draw. Uses ply (this node's) and mkPiece.
; Only positions which could be the same are compared, as that takes time, and different ones can have the same key: none after a
; pawn move or a capture (or a null move), and never the one two plies back.
label repetition
load8 r2 mkPiece
and r2 r2 7
skipneq r2 4
jmp repetitionNo
load8 r2 ply
dec2 r2
skipneq r4 0
jmp repetitionFrames ; a root move (the root has no frame)
load8 r3 r4 17 ; the parent's stage: quiet moves or the PV move?
skipneq r3 1
jmp repetitionQuiet
skipeq r3 4
jmp repetitionNo
label repetitionQuiet
skipgts r2 0
jmp repetitionFrames
load16 r4 r4
load16 r4 r4
label repetitionFrames
dec2 r2
skipgts r2 0
jmp repetitionHist
load16 r4 r4 ; 2 plies back
mov r5 r4
inc20 r5
load16 r5 r5
skipneq r5 r1
jmp repetitionYes
load16 r4 r4
jmp repetitionFrames
label repetitionHist
mov r3 0
sub r2 r3 r2 ; index into histKeys
label repetitionHistLoop
load8 r3 histCount
skiplt r2 r3
jmp repetitionNo
mov r3 histKeys
add r3 r3 r2
add r3 r3 r2
load16 r3 r3
skipneq r3 r1
jmp repetitionYes
inc2 r2
jmp repetitionHistLoop
label repetitionNo
mov r0 0
ret
label repetitionYes
mov r0 1
ret

; histReset() - the game history is just the current position
label histReset
mov r0 histCount
mov r1 0
store8 r0 r1
; fall through
; histPush() - adds the current position (hashKey), just after makeMove, to the front of histKeys; after a capture or a pawn move
; the older ones are forgotten, as they can't come back
label histPush
mov r0 histCount
mov r2 0
load8 r1 mkPiece
and r1 r1 7
skipneq r1 4
store8 r0 r2
load8 r1 mkUndoLow
skipeq r1 Empty
store8 r0 r2
load8 r1 r0
skipge r1 HistMax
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
load16 r0 hashKey
store16 r2 r0
ret
