; IrDA SIR transmitter: a UART character where every 0 is a light pulse of 3/16 bit. 16 ticks per bit.
; SET_BASE = LED, OUT_RIGHT, SET_COUNT 1. Host word: one byte.
.program irda_tx
.wrap_target
    pull block
    nop             [1]
    set pins, 1     [2]     ; start bit
    set pins, 0     [7]
    nop             [1]
    set y, 7
bit:
    out x, 1
    jmp !x pulse
    nop             [7]
    nop             [4]
    jmp y-- bit
    jmp stop
pulse:
    set pins, 1     [2]
    set pins, 0     [7]
    nop             [1]
    jmp y-- bit
stop:
    nop             [7]
    nop             [7]
.wrap
