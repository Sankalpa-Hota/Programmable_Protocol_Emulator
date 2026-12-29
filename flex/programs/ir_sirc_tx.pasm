; Sony SIRC infrared transmitter, 12 bits, LSB first, on a 40 kHz carrier, sent three times, 45 ms apart.
; One tick = a quarter carrier period = 6.25 us. SET_BASE = LED, OUT_RIGHT, timer in ticks.
; Host word: command (7 bits) + address (5 bits) << 7.
.program ir_sirc_tx
top:
    pull block
    mov isr, osr
    call frame
    call frame
    call frame
    jmp top
frame:
    mark
    mov osr, isr
    ldi x, 95               ; header 2.4 ms
hdr:
    set pins, 1
    set pins, 0     [1]
    jmp x-- hdr
    set y, 11
bit:
    set x, 22               ; pause 0.6 ms
gap:
    jmp x-- gap     [3]
    out x, 1
    jmp !x zero
    set x, 47               ; 1: 1.2 ms
    jmp burst
zero:
    set x, 23               ; 0: 0.6 ms
burst:
    set pins, 1
    set pins, 0     [1]
    jmp x-- burst
    jmp y-- bit
    ldi y, 225              ; 7200 ticks = 45 ms from start to start
    add y, y
    add y, y
    add y, y
    add y, y
    add y, y
rest:
    mov x, timer
    cmp x, y
    jmp c, rest
    ret
