; I2S transmitter, 16 bits per channel. SIDE_BASE = BCLK, SIDE_BASE + 1 = LRCK, OUT_BASE = SD.
; MSB first, AUTOPULL (16), 4 ticks per BCLK. LRCK changes one BCLK before the MSB. Host: left, right, left, ...
.program i2s_tx
.side_set 2
.wrap_target
    set x, 14           side 0b01
left:
    out pins, 1         side 0b00 [1]
    jmp x-- left        side 0b01 [1]
    out pins, 1         side 0b10 [1]
    set x, 14           side 0b11 [1]
right:
    out pins, 1         side 0b10 [1]
    jmp x-- right       side 0b11 [1]
    out pins, 1         side 0b00 [1]
.wrap
