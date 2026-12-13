; eval.s - the static evaluation (its terms are kept incrementally by make.s)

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
