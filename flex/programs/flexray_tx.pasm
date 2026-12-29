; FlexRay frame, 10 Mbit/s: transmission start (low), frame start (1), every byte with the byte start 1 0 before it,
; frame end 0 1. The frame waits in the engine's own memory: the host link is slower than the bus.
; 5 clocks per tick, one bit per tick from the line coder: OUT_BASE = SET_BASE = TXD, TXEN (low = on) = TXD + 1,
; SET_COUNT 2, TX_MODE 1, MSB first. Host: words - 1 (up to 62), then the words (header, data, CRC).
.program flexray_tx
    set y, 1
    mov y, ::y              ; the bits 1 0
.wrap_target
    set pins, 3
    pull block
    mem seek 63 own
    mov x, osr
    mov isr, x
    mem write own
    mem seek 0 own
load:
    pull block
    mov isr, osr
    mem write own
    jmp x-- load
    mem seek 63 own
    mem read own
    mov x, osr
    mem seek 0 own
    set pins, 0
    mov osr, null
    out pins, 6
    mov osr, y
    out pins, 1             ; frame start
word:
    mem read own
    mov isr, osr
    mov osr, y
    out pins, 2
    mov osr, isr
    out pins, 8
    mov isr, osr
    mov osr, y
    out pins, 2
    mov osr, isr
    out pins, 8
    jmp x-- word
    set x, 2
    mov osr, ::x
    out pins, 2             ; frame end
.wrap
