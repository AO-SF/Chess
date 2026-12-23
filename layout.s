; layout.s - the board and the line buffer, laid out after all the other variables (it is required last)
;
; The board must be at 0x8100 (BoardBase): squares are pointers whose low byte is the 0x88 index. ramPad
; fills the space after the other variables, and build.sh checks the result: when a variable is added or
; removed elsewhere, change ramPad by the opposite amount.
; padLow/padHigh are off-board bytes either side, so that knight jumps from any square stay in our RAM.
ab ramPad RamPad ; (RamPad: a const of the front end)
ab padLow 33
ab board 128
ab padHigh 25
ab wList 17
ab wCount 1
ab bList 17
ab bCount 1
aw bookSize 1 ; book.s: entries in the book file (0: no book)
aw bookCount 1 ; the entries probed: bookSize, or 0 once the game has left the book
ab bookFd 1
ab pvTable 72 ; pv.s: rows 0..PvPlies-1 of PvPlies, PvPlies-1, ... 1 moves
aw histKeys HistMax ; history.s: keys of the game's positions, newest (the root) first
ab histCount 1
ab histTo 128 ; search.s: how good quiet moves to each square have been lately: white's at the 0x88 square, black's 8 further on
; the front end's own arrays (FrontRamSize, FrontRam2Size: consts of the front end)
ab frontRam FrontRamSize
ab frontRam2 FrontRam2Size
; lineBuf comes last: the command loop puts the stack just after it, and the search starts the stack at it
ab lineBuf LineBufSize ; (LineBufSize: a const of the front end)
