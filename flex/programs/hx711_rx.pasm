; HX711 weighing-scale converter: waits for DOUT low (conversion ready), reads 24 bits, MSB first, and sends the 25th
; clock that starts the next conversion (channel A, gain 128). One tick = 1 us. SIDE_BASE = PD_SCK, IN_BASE = DOUT.
; To the host: bits 23..8, then bits 7..0. AUTOPUSH (16).
.program hx711_rx
.side_set 1
.wrap_target
    wait 0 inpin 0  side 0
    set x, 23       side 0
bit:
    nop             side 1
    in pins, 1      side 1
    jmp x-- bit     side 0 [1]
    nop             side 1 [1]
    push block      side 0
.wrap
