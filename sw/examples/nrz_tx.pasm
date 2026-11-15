; Plain NRZ frame sender through the line coder: a start bit (0), 16 data bits MSB first, then the line idles
; high for at least 5 bit times. One bit per tick, no stuffing, no encoding: the serial mode of the coder.
; Pins: TX = OUT_BASE = SET_BASE (SET_COUNT 1).
; Configuration: TX_MODE=1 (serial), STUFF_N=0, OUT_RIGHT=0, CLKDIV + 1 = clocks per bit.
; Host, per frame: push (data >> 1) (bit 15 is the start bit, 0), then (data & 1) << 15.
;   Both words are taken before the frame starts, so a slow host only lengthens the idle time between frames.
;   The second OUT is queued while the serializer still holds 15 bits, so there is no gap before data bit 0.
.program nrz_tx
    set pins, 1             ; idle high
.wrap_target
    pull block
    mov x, osr              ; start bit and data bits 15 to 1
    pull block
    mov y, osr              ; data bit 0
    mov osr, x
    out pins, 16
    mov osr, y
    out pins, 1             ; queued behind the 15 bits still in the serializer
    set pins, 1     [4]     ; waits for the coder to drain, then 5 idle bits
.wrap
