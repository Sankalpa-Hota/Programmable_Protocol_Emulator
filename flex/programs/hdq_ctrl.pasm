; HDQ controller (battery gauges): break, bytes LSB first, and a byte read back. Open drain. One tick = 2 us.
; SET_BASE = IN_BASE = the line (SET_COUNT 1), OUT_RIGHT, IN_RIGHT.
; Host word: bit 0 = send a break first, bits 8..1 = byte, bit 9 = read a byte afterwards (popped by the host).
.program hdq_ctrl
    set pins, 0
    set pindirs, 0
.wrap_target
top:
    pull block
    out x, 1
    jmp !x byte
    set pindirs, 1
    set x, 11
brk:
    jmp x-- brk     [7]     ; 194 us low
    set pindirs, 0  [7]     ; recovery 48 us
    nop             [7]
    nop             [7]
byte:
    set y, 7
bit:
    out x, 1
    set pindirs, 1
    jmp !x zero
    nop             [7]     ; 1: low for 38 us
    nop             [7]
    nop
    set pindirs, 0
    set x, 10
    jmp rest
zero:
    set x, 5                ; 0: low for 102 us
low:
    jmp x-- low     [7]
    set pindirs, 0
    set x, 5
rest:
    jmp x-- rest    [7]
    jmp y-- bit
    out x, 1
    jmp !x top
    set y, 7
rbit:
    wait 0 edge 0           ; the device starts each bit
    set x, 3
smp:
    jmp x-- smp     [7]     ; 66 us later a 1 is high again
    in pins, 1
    wait 1 inpin 0
    jmp y-- rbit
    push block
.wrap
