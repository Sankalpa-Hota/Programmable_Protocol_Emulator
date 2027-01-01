; RC5 infrared transmitter: 14 Manchester bits, MSB first, on a 36 kHz carrier; 1 = pause then burst.
; One tick = 1/12 carrier period (duty 1/4); half a bit = 32 periods = 384 ticks. The carrier keeps its phase from
; one half bit to the next. SET_BASE = LED, SET_COUNT 1, PULL_THRESH 14.
; Host word: start bits 11, toggle, 5 address bits, 6 command bits.
.program ir_rc5_tx
.wrap_target
    pull block
    set y, 13
bit:
    out x, 1
    jmp !x zero
    call space
    call mark
    jmp y-- bit
    jmp pause
zero:
    call mark
    call space
    jmp y-- bit
pause:
    ldi y, 99               ; 114 ms from start to start: 100 half bits of pause
gap:
    call space
    jmp y-- gap
.wrap
mark:
    set x, 30
m1:
    set pins, 1     [2]
    set pins, 0     [7]
    jmp x-- m1
    set pins, 1     [2]
    set pins, 0     [2]
    ret
space:
    set x, 46
s1:
    jmp x-- s1      [7]
    nop             [4]
    ret
