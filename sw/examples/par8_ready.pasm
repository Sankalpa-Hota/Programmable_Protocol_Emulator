; 8-bit parallel writer with a READY handshake: a byte is strobed only when the device says it can take one.
; Pins: D0..D7 = OUT_BASE..OUT_BASE+7, SIDE_BASE = WR, SIDE_BASE+1 = RD (held high), SET_BASE = CS (SET_COUNT 1),
;   READY = pin 14 (input, high when the device can accept a byte; the device drops it while it is busy).
; Configuration: OUT_RIGHT=1 (the low 8 bits of the word land on D0..D7), CLKDIV sets the strobe width.
; Host protocol: push (number of bytes - 1), then one byte per word.
.program par8_ready
.side_set 2
.define IDLE 3                      ; WR = 1, RD = 1
.define WR 2                        ; WR = 0, RD = 1
.define READY 14
    set pins, 1         side IDLE   ; CS high
.wrap_target
    pull block          side IDLE   ; number of bytes - 1
    mov x, osr          side IDLE
    set pins, 0         side IDLE   ; CS low
byte:
    pull block          side IDLE
    out pins, 8         side IDLE   ; data on D0..D7 before WR falls
    wait 1 pin READY    side IDLE   ; hold the data until the device is ready
    nop                 side WR   [1]   ; WR low
    jmp x-- byte        side IDLE       ; WR rises: the device latches
    set pins, 1         side IDLE       ; CS high
.wrap
