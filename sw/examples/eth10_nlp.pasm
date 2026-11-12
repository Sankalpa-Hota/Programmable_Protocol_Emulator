; 10BASE-T normal link pulses (NLP), IEEE 802.3 clause 14: while no frames are sent, a single positive
; pulse of about 100 ns every 16 ms (8 to 24 ms allowed) tells the partner that the link is up.
; Pins: TD+ = SET_BASE, TD- = SET_BASE + 1. Configuration: SET_COUNT=2, CLKDIV = 3 at 40 MHz (100 ns tick).
; Host: push the gap count G once. One pulse period is 3 + 8 x (G + 1) ticks:
;   G = 19999 gives 160,003 ticks = 16.0003 ms at 40 MHz.
.program eth10_nlp
    pull block              ; gap count G
    mov y, osr
.wrap_target
    set pins, 1             ; link pulse: TD+ high, TD- low for one tick (100 ns)
    set pins, 0             ; idle
    mov x, y
gap:
    jmp x-- gap     [7]     ; 8 ticks per count
.wrap
