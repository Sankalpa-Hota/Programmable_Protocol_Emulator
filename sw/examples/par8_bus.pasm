; 8-bit bidirectional parallel bus: write a block of bytes, turn the bus around, read the same number back.
; Pins: D0..D7 = OUT_BASE..OUT_BASE+7 = IN_BASE..IN_BASE+7 (OUT_COUNT 8), SIDE_BASE = WR, SIDE_BASE+1 = RD,
;   SET_BASE = CS (SET_COUNT 1).
; Configuration: OUT_RIGHT=1, IN_RIGHT=0, CLKDIV sets the bus speed. Directions change through MOV PINDIRS:
;   all outputs for the writes, all inputs one tick before the first RD, so the two sides never drive at once.
; Host protocol: push (number of bytes - 1), then the bytes; the same number of words comes back.
.program par8_bus
.side_set 2
.define IDLE 3                      ; WR = 1, RD = 1
.define WR 2                        ; WR = 0, RD = 1
.define RD 1                        ; WR = 1, RD = 0
    set pins, 1         side IDLE   ; CS high
.wrap_target
    pull block          side IDLE   ; number of bytes - 1
    mov x, osr          side IDLE
    mov y, osr          side IDLE
    mov pindirs, ~null  side IDLE   ; D0..D7 are outputs
    set pins, 0         side IDLE   ; CS low
wr:
    pull block          side IDLE
    out pins, 8         side IDLE [1]
    nop                 side WR   [1]   ; WR low
    jmp x-- wr          side IDLE       ; WR rises: the device latches
    mov pindirs, null   side IDLE [1]   ; turnaround: release the bus, nobody drives for 2 ticks
rd:
    nop                 side RD   [1]   ; RD low: the device drives
    in pins, 8          side RD
    push block          side IDLE      ; RD high
    jmp y-- rd          side IDLE
    set pins, 1         side IDLE      ; CS high
.wrap
