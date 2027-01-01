; DMX512 transmitter: 250 kbaud, 8 data bits, 2 stop bits, 8 ticks per bit (0.5 us per tick).
; SET_BASE = OUT_BASE = the line. OUT_RIGHT. Host: one word per slot, slot << 1; bit 0 set = send a break first.
.program dmx512_tx
    set pins, 1
.wrap_target
    pull block
    out x, 1
    jmp !x slot
    set pins, 0
    set x, 24
brk:
    jmp x-- brk     [7]     ; break: 200 ticks = 100 us
    set pins, 1     [7]     ; mark after break: 24 ticks = 12 us
    nop             [7]
    nop             [6]
slot:
    set x, 7
    set pins, 0     [7]     ; start bit
bit:
    out pins, 1     [6]
    jmp x-- bit
    set pins, 1     [7]     ; two stop bits
    nop             [3]
.wrap
