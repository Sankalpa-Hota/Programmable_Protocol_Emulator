; 10BASE-T frame burst (10 Mbit/s, Manchester), IEEE 802.3 clause 14.
; Pins: TD+ = OUT_BASE = SET_BASE, TD- = OUT_BASE + 1 (the line coder drives TD- as the complement).
; Configuration: OUT_RIGHT=1 (Ethernet is LSB first), AUTOPULL=1, PULL_THRESH=0 (16), SET_COUNT=2,
;   TX_MODE=3 (Manchester: first half of a bit is its complement, second half its value), TX_DIFF=1,
;   STUFF_N=0, one bit per tick: CLKDIV = 3 at 40 MHz (4 clocks per bit, Manchester halves of 2 clocks).
; Host, per frame: push (number of 16-bit words - 1), then the words: preamble 0x5555 x 3, 0xD555
;   (preamble byte and start delimiter), then the frame bytes, two per word, first byte low.
;   The engine takes the count and the first word at once, so 5 words wait (OSR and the 4-word FIFO);
;   then the host sets IRQ flag 1 (IRQ register bit 9) to start and pushes the rest. The host link
;   is slower than the line, so only a short burst fits: see 19 Stretch goals, section 2.
.program eth10_tx
    set pins, 0             ; idle: TD+ = TD- = 0 (no differential voltage)
.wrap_target
    pull block              ; number of words - 1
    mov x, osr
    pull block              ; the first word waits in the OSR
    wait 1 irq 1            ; the host's start (clears the flag)
word:
    out pins, 16            ; 16 bits, Manchester-coded by the line coder
    jmp x-- word
    set pins, 1     [2]     ; end of frame (TP_IDL): TD+ high, TD- low; waits for the coder to drain
    set pins, 0             ; idle
.wrap
