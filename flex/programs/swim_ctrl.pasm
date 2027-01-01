; SWIM debug controller (STM8), low speed: a bit is 22 clocks of 8 MHz; 1 = 2 low, 0 = 20 low. Open drain.
; One tick = 125 ns. SET_BASE = IN_BASE = the line. OUT_RIGHT = 0, IN_RIGHT = 0 (MSB first).
; Host words: 1 ttt tttt tttt tttt = pulse: low then high for 8 (t + 1) ticks each (entry sequence).
;   00 nnnn b... = send n + 1 bits (start, data, parity), then pop the acknowledge (1 = accepted).
;   01 = read a frame: pops start, 8 bits and parity, and acknowledges it.
.program swim_ctrl
    set pins, 0
    set pindirs, 0
.wrap_target
top:
    pull block
    out x, 1
    jmp !x frame
    out x, 15
    mov y, x
    set pindirs, 1
plow:
    jmp x-- plow    [7]
    set pindirs, 0
phigh:
    jmp y-- phigh   [7]
    jmp top
frame:
    out x, 1
    jmp x-- read
    out y, 4
wbit:
    out x, 1
    set pindirs, 1
    jmp !x zero
    set pindirs, 0  [7]
    nop             [7]
    jmp next        [1]
zero:
    nop             [7]
    nop             [7]
    nop             [1]
    set pindirs, 0
next:
    jmp y-- wbit
    wait 0 inpin 0  [7]     ; the acknowledge comes from the target
    nop             [1]
    in pins, 1
    wait 1 inpin 0
    push block
    jmp top
read:
    set y, 9
rbit:
    wait 0 inpin 0  [7]
    nop             [1]
    in pins, 1
    wait 1 inpin 0
    jmp y-- rbit
    push block      [7]
    nop             [7]     ; the last bit lasts 22 clocks from its start
    nop             [3]
    set pindirs, 1  [1]     ; acknowledge
    set pindirs, 0  [7]
    nop             [7]
.wrap
