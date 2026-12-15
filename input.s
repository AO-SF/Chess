; input.s - reading lines from stdin, and small string parsing helpers

aw readOffset 2 ; 32 bit offset into stdin, for when it is a file

; readLine() - reads a line from stdin into lineBuf (without the newline/CR), returns r0=length read (0 at the
; end of input). A line too long for lineBuf is discarded (read to its end) and returned as an empty line.
db lineTooLongStr 'info string line too long\n',0
label readLine
call readLineRaw
skipneq r0 0
ret ; end of input
skipeq r1 0
ret ; whole line
mov r2 LineBufSize
dec r2
skipeq r0 r2
ret ; last line, without a newline
label readLineDiscard
call readLineRaw
skipneq r0 0
jmp readLineDiscarded
skipneq r1 0
jmp readLineDiscard
label readLineDiscarded
mov r0 lineTooLongStr
call puts0
mov r0 lineBuf
mov r1 0
store8 r0 r1
mov r0 1
ret

; readLineRaw() - one readline syscall into lineBuf; returns r0=bytes read, r1=1 if they ended with a newline.
; Trims the CR/LF. Keeps a 32 bit offset so that stdin can be a file.
label readLineRaw
mov r0 SyscallIdReadLine
mov r1 FdStdin
mov r2 readOffset
mov r3 lineBuf
mov r4 LineBufSize
syscall
push16 r0
; readOffset+=r0
mov r1 readOffset
inc2 r1
load16 r2 r1
add r3 r2 r0
store16 r1 r3
skiplt r3 r2
jmp readLineTrim
dec2 r1
load16 r2 r1
inc r2
store16 r1 r2
; Scan to the end (readline null-terminates): note whether there was a LF, as without one the line was
; longer than the buffer, and cut the line at its first CR or LF
label readLineTrim
mov r3 0 ; LF seen
mov r4 0 ; first CR/LF
mov r0 lineBuf
label readLineTrimLoop
load8 r1 r0
skipneq r1 0
jmp readLineTrimEnd
cmp r2 r1 10
skipneq r2
mov r3 1
skipeq r2
jmp readLineTrimNotLf
skipneq r4 0
mov r4 r0
label readLineTrimNotLf
skipeq r1 13
jmp readLineTrimNext
skipneq r4 0
mov r4 r0
label readLineTrimNext
inc r0
jmp readLineTrimLoop
label readLineTrimEnd
skipneq r4 0
jmp readLineRawDone
mov r1 0
store8 r4 r1
label readLineRawDone
mov r1 r3
pop16 r0
ret

; skipSpaces(r0=str) - returns r0 advanced past spaces and tabs
label skipSpaces
load8 r1 r0
mov r2 ' '
skipneq r1 r2
jmp skipSpacesNext
cmp r2 r1 9
skipeq r2
ret
label skipSpacesNext
inc r0
jmp skipSpaces

; matchWord(r0=str, r1=word) - if str starts with word followed by a space or the end, returns r0=pointer
; after it with spaces skipped, else 0
label matchWord
load8 r2 r1
skipneq r2 0
jmp matchWordEnd
load8 r3 r0
cmp r3 r2 r3
skipeq r3
jmp matchWordFail
inc r0
inc r1
jmp matchWord
label matchWordEnd
load8 r2 r0
cmp r3 r2 r2
skipneqz r3
ret
mov r3 ' '
cmp r3 r2 r3
skipeq r3
jmp matchWordFail
jmp skipSpaces
label matchWordFail
mov r0 0
ret

; strToInt(r0=str) - returns r0=unsigned decimal value of the digits at str, r1=pointer after them
label strToInt
mov r1 r0
mov r0 0
label strToIntLoop
load8 r2 r1
sub r2 r2 '0'
mov r3 10
cmp r4 r2 r3
skiplt r4
ret
mul r0 r0 r3
add r0 r0 r2
inc r1
jmp strToIntLoop
