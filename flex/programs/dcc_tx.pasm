; DCC track signal (model railway): preamble, packet bytes with a 0 before each, error byte made here, end bit 1.
; A 1 is two halves of 58 us, a 0 two halves of 100 us; the two track wires are opposite. One tick = 1 us.
; Without packets it sends 1 bits. SET_BASE = track A, B = A + 1. PULL_THRESH 9, MSB first.
; Host word: byte << 1 | 1 if another byte of this packet follows.
.program dcc_tx
idle:
    set y, 15               ; at least 14 ones
pre:
    set x, 1
    call send
    jmp y-- pre
    jmp txempty, idle
byte:
    set x, 0
    call send
    pull block
    mov x, isr
    xor x, osr
    mov isr, x              ; running XOR of the bytes
    set y, 7
bit:
    out x, 1
    call send
    jmp y-- bit
    out x, 1
    jmp !x last
    jmp byte
last:
    set x, 0
    call send
    mov osr, isr
    mov isr, null
    set y, 7
ebit:
    out x, 1
    call send
    jmp y-- ebit
    jmp idle
send:
    jmp !x zero
    set pins, 1
    set x, 6
h1:
    jmp x-- h1      [7]
    set pins, 2
    set x, 5
h2:
    jmp x-- h2      [7]
    nop             [2]
    ret
zero:
    set pins, 1
    set x, 11
z1:
    jmp x-- z1      [7]
    nop             [1]
    set pins, 2
    set x, 11
z2:
    jmp x-- z2      [7]
    ret
