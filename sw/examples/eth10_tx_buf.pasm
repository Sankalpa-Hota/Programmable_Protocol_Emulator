; 10BASE-T full frames (10 Mbit/s, Manchester) sent from the packet buffer: the program memory of the
; partner engine (engine e^1), which must be stopped. IEEE 802.3 clause 14.
; Pins: TD+ = OUT_BASE = SET_BASE, TD- = OUT_BASE + 1. Configuration: OUT_RIGHT=1, AUTOPULL=0,
;   PULL_THRESH=0 (16), SET_COUNT=2, TX_MODE=3 (Manchester), TX_DIFF=1, CLKDIV = 3 at 40 MHz.
; Host, per frame: write the frame into the partner's memory from word 0 (preamble 0x5555 x 3, 0xD555,
;   then the frame bytes two per word, first byte low, frame check sequence included; at most 64 words),
;   then push the number of words - 1. The line is fed from the buffer, so the host link speed no
;   longer limits the frame length.
.program eth10_tx_buf
    set pins, 0             ; idle: TD+ = TD- = 0
.wrap_target
    pull block              ; number of words - 1
    mov x, osr
    mem seek 0
word:
    mem read                ; OSR = next buffer word
    out pins, 16            ; Manchester-coded by the line coder
    jmp x-- word
    set pins, 1     [2]     ; end of frame (TP_IDL); waits for the coder to drain
    set pins, 0             ; idle
.wrap
