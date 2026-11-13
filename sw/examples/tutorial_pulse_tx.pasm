; Pulse-width transmitter, the protocol written in docs/QUICKSTART.md.
; Every bit is 9 ticks and starts with the line low. Bit 1: low 3 ticks, high 6. Bit 0: low 7 ticks, high 2.
; 8 bits per byte, LSB first, line idles high.
; Pins: SET_BASE = the data line (SET_COUNT 1).
; Configuration: OUT_RIGHT=1 (LSB first). The host pushes one byte per FIFO word.
.program tutorial_pulse_tx
    set pins, 1             ; idle high
start:
    pull block              ; wait for a byte from the host
    ldi x, 7                ; 8 bits
bit:
    set pins, 0             ; every bit starts low
    out y, 1                ; next data bit
    jmp !y zero
    set pins, 1     [4]     ; bit 1: high after 3 ticks low
    jmp x-- bit             ; 3 + 5 + 1 = 9 ticks
    jmp start
zero:
    nop             [3]     ; bit 0: stay low for 7 ticks
    set pins, 1
    jmp x-- bit             ; 3 + 4 + 1 + 1 = 9 ticks
    jmp start
