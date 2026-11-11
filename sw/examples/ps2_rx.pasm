; PS/2 receiver (keyboard or mouse to host). The device drives the clock (10-16.7 kHz); data is
; valid on the falling clock edge. Frame: start (0), 8 data bits LSB first, odd parity, stop (1).
; Pins: IN_BASE = DATA, IN_BASE+1 = CLK. Configuration: IN_RIGHT=1.
; Each frame is pushed as an 11-bit word (bit 0 = start, bits 1-8 data, bit 9 parity, bit 10 stop),
; right-justified, so the host checks start, parity and stop.
.program ps2_rx
.wrap_target
    ldi x, 10
bit:
    wait 0 edge 1           ; falling clock edge
    in pins, 1
    jmp x-- bit
    push block
.wrap
