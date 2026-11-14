; 8-bit parallel bus writer: one byte per WR strobe, active-low WR and RD on side-set, CS on SET.
; Pins: D0..D7 = OUT_BASE..OUT_BASE+7 (OUT_COUNT 8), SIDE_BASE = WR, SIDE_BASE+1 = RD, SET_BASE = CS (SET_COUNT 1).
; Configuration: OUT_RIGHT=1 (the low 8 bits of the word land on D0..D7), CLKDIV sets the bus speed:
;   data is put on the bus 2 ticks before WR falls, WR stays low 2 ticks, data is held 1 tick after it rises.
; Host protocol: push (number of bytes - 1), then one byte per word.
.program par8_write
.side_set 2
.define IDLE 3                      ; WR = 1, RD = 1
.define WR 2                        ; WR = 0, RD = 1
    set pins, 1         side IDLE   ; CS high
.wrap_target
    pull block          side IDLE   ; number of bytes - 1
    mov x, osr          side IDLE
    set pins, 0         side IDLE   ; CS low
byte:
    pull block          side IDLE
    out pins, 8         side IDLE [1]   ; data on D0..D7, setup time before WR falls
    nop                 side WR   [1]   ; WR low
    jmp x-- byte        side IDLE       ; WR rises: the device latches; the data stays until the next OUT
    set pins, 1         side IDLE       ; CS high
.wrap
