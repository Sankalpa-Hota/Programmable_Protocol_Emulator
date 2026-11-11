; UART transmitter, 8 data bits, no parity, 1 stop bit (8N1), LSB first.
; Configuration: OUT_RIGHT=1, OUT_BASE = SET_BASE = TX pin, SET_COUNT = 1.
; Timing: one bit = 8 ticks, so CLKDIV + 1 = f_clk / (8 * baud).
; The host pushes one byte per FIFO word (value 0x00..0xFF).
.program uart_tx
    set pins, 1             ; line idles high
.wrap_target
    pull block              ; wait for a byte (line stays high = stop bit / idle)
    set pins, 0     [6]     ; start bit: 7 ticks + 1 tick for the ldi = 8 ticks
    ldi x, 7
bit:
    out pins, 1     [6]     ; data bit: 7 ticks here + 1 tick for the jmp = 8 ticks
    jmp x-- bit
    set pins, 1     [6]     ; stop bit: 7 ticks + 1 tick for the pull = 8 ticks
.wrap
