; NEC infrared transmitter with its 38 kHz carrier. One tick = a quarter carrier period (duty 1/4).
; SET_BASE = LED (SET_COUNT 1), OUT_RIGHT, AUTOPULL (16).
; Host, per key: address + complement << 8, command + complement << 8.
.program ir_nec_tx
top:
    jmp txempty, top
    ldi x, 171              ; leader: 342 carrier periods = 9 ms
    add x, x
    sub x, 1
    call mark
    ldi x, 169              ; 4.5 ms
    call space
    set y, 31
bit:
    set x, 20               ; 21 periods = 0.56 ms
    call mark
    out x, 1
    jmp !x zero
    set x, 42               ; a 1 has 43 periods more
    call space
zero:
    set x, 18
    call space
    jmp y-- bit
    set x, 20
    call mark
    ldi x, 255              ; 40 ms pause
    add x, x
    add x, x
    add x, x
    call space
    jmp top
mark:
    set pins, 1
    set pins, 0     [1]
    jmp x-- mark
    ret
space:
    jmp x-- space   [3]
    ret
