; eval.s - the static evaluation (its terms are kept incrementally by make.s)

; evaluate() - returns r0=score from the side to move's point of view: the middle and end game scores blended
; by the phase, eg+(mg-eg)*phase/24 (phase capped at 24). The product is done on the magnitude of mg-eg
; (as mul and div are unsigned), capped at 2730 so that it fits in 16 bits. Preserves r1-r4.
label evaluate
push16 r1
push16 r2
load16 r0 scoreMg
load16 r1 scoreEg
sub r0 r0 r1 ; d=mg-eg
load8 r2 phase
skiple r2 24
mov r2 24
skipges r0 0
jmp evaluateNegative
mov r5 2730
skiple r0 r5
mov r0 2730
mul r0 r0 r2
div r0 r0 24
add r0 r1 r0
jmp evaluateMop
label evaluateNegative
mov r5 0
sub r0 r5 r0
mov r5 2730
skiple r0 r5
mov r0 2730
mul r0 r0 r2
div r0 r0 24
sub r0 r1 r0
; mop-up: if one side has a bare king (and the other doesn't), the other side gets a bonus for that king's distance
; from the centre and for the kings being close (mopCentreTable, mopDistTable: tools/gentables.py)
label evaluateMop
load8 r2 bCount
skipneq r2 1
jmp evaluateMopBlack
load8 r2 wCount
skipneq r2 1
jmp evaluateMopWhite
label evaluateSide
pop16 r2
pop16 r1
load8 r5 stm
skipeq r5 0
jmp evaluateBlack
add r0 r0 EvalTempo
ret
label evaluateBlack
mov r5 0
sub r0 r5 r0
add r0 r0 EvalTempo
ret

; black has a bare king: r0 (white's point of view) += the mop-up bonus. Uses r1, r2 (restored by evaluateSide).
label evaluateMopBlack
load8 r2 wCount
skipneq r2 1
jmp evaluateSide ; both kings bare
load8 r2 bList ; the bare king's square
mov r5 mopCentreTable
add r1 r2 r5
load8 r1 r1
add r0 r0 r1
load8 r1 wList
sub r2 r2 r1
add r2 r2 119
mov r5 mopDistTable
add r2 r2 r5
load8 r1 r2
add r0 r0 r1
jmp evaluateSide

; white has a bare king (and black doesn't): r0 -= the mop-up bonus
label evaluateMopWhite
load8 r2 wList ; the bare king's square
mov r5 mopCentreTable
add r1 r2 r5
load8 r1 r1
sub r0 r0 r1
load8 r1 bList
sub r2 r2 r1
add r2 r2 119
mov r5 mopDistTable
add r2 r2 r5
load8 r1 r2
sub r0 r0 r1
jmp evaluateSide
