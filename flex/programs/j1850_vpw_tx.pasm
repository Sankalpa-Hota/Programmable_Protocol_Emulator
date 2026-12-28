; SAE J1850 VPW transmitter (10.4 kbit/s): a bit is the length of a pulse, and the level alternates.
; Passive: 0 = 64 us, 1 = 128 us. Active: 1 = 64 us, 0 = 128 us. One tick = 8 us. SET_BASE = the line.
; OUT_RIGHT = 0 (MSB first), AUTOPULL (16). Host: number of bit pairs - 1, then the bytes, two per word.
.program j1850_vpw_tx
.wrap_target
    set pins, 0
    out y, 16
    set x, 4
ifs:
    jmp x-- ifs     [7]     ; at least 300 us between frames
    set pins, 1     [7]     ; start of frame: 200 us active
    nop             [7]
    nop             [7]
    nop
pair:
    set pins, 0
    out x, 1
    jmp !x ps
    nop             [7]
ps:
    nop             [4]
    set pins, 1
    out x, 1
    jmp x-- as
    nop             [7]
as:
    nop             [3]
    jmp y-- pair
.wrap
