; 8-bit parallel bus reader: one byte per RD strobe, active-low WR and RD on side-set, CS on SET.
; Pins: D0..D7 = OUT_BASE..OUT_BASE+7 = IN_BASE..IN_BASE+7 (OUT_COUNT 8), SIDE_BASE = WR, SIDE_BASE+1 = RD,
;   SET_BASE = CS (SET_COUNT 1). The engine owns D0..D7 but turns them to inputs with its first instruction.
; Configuration: IN_RIGHT=0 (the 8 pins arrive as one byte in the low bits of the word), CLKDIV sets the bus speed:
;   RD stays low 3 ticks, the bus is sampled on the third, so the device has 2 ticks to drive after RD falls.
; Host protocol: push (number of bytes - 1); one word per byte comes back.
.program par8_read
.side_set 2
.define IDLE 3                      ; WR = 1, RD = 1
.define RD 1                        ; WR = 1, RD = 0
    mov pindirs, null   side IDLE   ; D0..D7 are inputs
    set pins, 1         side IDLE   ; CS high
.wrap_target
    pull block          side IDLE   ; number of bytes - 1
    mov x, osr          side IDLE
    set pins, 0         side IDLE   ; CS low
byte:
    nop                 side RD   [1]   ; RD low: the device drives the bus
    in pins, 8          side RD        ; sample D0..D7 while RD is still low
    push block          side IDLE      ; RD high
    jmp x-- byte        side IDLE
    set pins, 1         side IDLE      ; CS high
.wrap
