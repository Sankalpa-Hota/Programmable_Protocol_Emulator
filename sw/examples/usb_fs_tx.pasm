; Full-speed USB packet sender (12 Mbit/s), up to 64 data bytes, with the CRC16 computed on the chip.
; The line is faster than the host port, so the packet is collected in the engine's own memory first and
; then sent without a gap. Same line coder settings as usb_ls_tx, with the two wires exchanged: full speed
; idles (J) with D+ high.
; Pins: D- = OUT_BASE = SET_BASE, D+ = OUT_BASE + 1 (the line coder drives D+ as the complement).
; Configuration: OUT_RIGHT=1, SET_COUNT=2, TX_MODE=2 (NRZI), TX_DIFF=1, STUFF_N=6, STUFF_ANY=0,
;   CRC_ON_OUT=1, POLY=0xA001, one bit per tick: CLKDIV + 1 = f_clk / 12 MHz (4 at 60 MHz).
; Host, for each packet: push (number of words - 1), the words, then (number of data bytes - 1).
;   Words: (PID << 8) | 0x80 first (the SYNC byte 0x80 leaves first), then the data, two bytes per word,
;   low byte first. At least one data byte.
.program usb_fs_tx
    set pins, 2             ; idle J (D+ = 1, D- = 0)
.wrap_target
    mem seek 0 own
    pull block              ; number of words - 1
    mov y, osr
fill:
    pull block
    mov isr, osr
    mem write own
    jmp y-- fill
    pull block              ; number of data bytes - 1: the packet is complete
    mov x, osr
    mem seek 0 own
    mem read own
    out pins, 16            ; SYNC and PID
    mov crc, ~null          ; the CRC16 covers the data bytes only
word:
    mem read own
    out pins, 8             ; low byte
    jmp x-- high
    jmp tail
high:
    out pins, 8             ; high byte
    jmp x-- word
tail:
    mov osr, ~crc           ; USB sends the inverted CRC16, LSB first
    out pins, 16
    set pins, 0     [1]     ; end of packet: SE0 for two bit times; waits for the coder to drain
    set pins, 2             ; then J
.wrap
