; I2S receiver (the other side makes the clocks): 16-bit slots, MSB one clock after the word select edge, left (WS = 0)
; first. IN_BASE = SD, BCLK = SD + 1, WS = SD + 2 = JMP_PIN. CLKDIV 0, AUTOPUSH (16). WS is checked around the
; last bit of every pair: after a lost clock the program finds the frame again, and the host still gets pairs.
.program i2s_rx
    jmp sync
lost:
    push noblock
sync:
    wait 1 inpin 2
    wait 0 inpin 2
    wait 1 edge 1           ; last bit of the frame before
.wrap_target
    set x, 30
bit:
    wait 1 edge 1
    in pins, 1
    jmp x-- bit
    jmp !pin, lost          ; WS is high up to here
    wait 1 edge 1
    in pins, 1
    jmp pin, sync           ; and low at the last bit
.wrap
