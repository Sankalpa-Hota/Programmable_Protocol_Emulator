; DShot600 motor throttle: 12 bits from the host, the 4-bit checksum made here, MSB first. 8 ticks per bit:
; 1 = 6 ticks high, 0 = 3 ticks high. SET_BASE = signal. Host word: throttle << 1 | telemetry.
.program dshot_tx
.wrap_target
    pull block
    mov x, osr
    mov y, osr
    shr y, y
    shr y, y
    shr y, y
    shr y, y
    xor x, y
    shr y, y
    shr y, y
    shr y, y
    shr y, y
    xor x, y                ; v ^ v >> 4 ^ v >> 8
    in osr, 12
    in x, 4
    mov osr, isr
    mov isr, null
    set y, 15
bit:
    set pins, 1
    out x, 1
    jmp !x zero
    nop             [2]
    set pins, 0
    jmp y-- bit
    jmp gap
zero:
    set pins, 0     [3]
    jmp y-- bit
gap:
    set x, 3                ; at least 2 us low between frames
g1:
    jmp x-- g1      [7]
.wrap
