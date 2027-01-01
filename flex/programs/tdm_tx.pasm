; TDM audio transmitter, four 16-bit slots, frame sync one bit ahead of slot 0. Two ticks per bit.
; SIDE_BASE = BCLK, FS = BCLK + 1, OUT_BASE = data, AUTOPULL (16), MSB first. Data changes on the falling edge.
.program tdm_tx
.side_set 2
    set x, 62       side 0
.wrap_target
bit:
    out pins, 1     side 0
    jmp x-- bit     side 1
    out pins, 1     side 2  ; last bit of slot 3: frame sync
    set x, 62       side 3
.wrap
