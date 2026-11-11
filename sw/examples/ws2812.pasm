; WS2812 ("NeoPixel") LED driver: one wire, pulse-width coded, 10 ticks per bit.
;   0 bit: high 3 ticks, low 7 ticks        1 bit: high 7 ticks, low 3 ticks
; With a 120 ns tick: 360 / 840 ns high, 1.2 us per bit (800 kbit/s), inside the WS2812 limits.
; Pins: SIDE_BASE = DIN. Configuration: AUTOPULL, OUT_RIGHT=0, PULL_THRESH=8 (one byte per word,
; G R B order per LED). When the FIFO runs empty the line stays low, which latches the LEDs.
.program ws2812
.side_set 1
.wrap_target
bit:
    out x, 1        side 0 [2]  ; low: 3 ticks (stalls here, low, when out of data)
    jmp !x zero     side 1 [2]  ; high: 3 ticks
    jmp bit         side 1 [3]  ; a 1 bit stays high 4 more ticks
zero:
    nop             side 0 [3]  ; a 0 bit goes low 4 ticks early
.wrap
