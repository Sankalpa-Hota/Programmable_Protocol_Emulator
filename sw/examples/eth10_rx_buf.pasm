; 10BASE-T frame receiver (10 Mbit/s, Manchester) into the packet buffer: the program memory of the
; partner engine (engine e^1), which must be stopped. IEEE 802.3 clause 14.
; Pins: RD+ = IN_BASE = EV_PIN, RD- = IN_BASE + 1. The engine drives no pin.
; Configuration: TX_MODE=3 (Manchester decoding), RX_SYNC=1, RX_CODE=1, IN_RIGHT=1, OUT_RIGHT=1,
;   AUTOPUSH=0, CLKDIV + 1 = clocks per bit (5 at 50 MHz: the receive window then has a one-clock
;   guard band; 4 at 40 MHz works within +-0.1%), OUT_BASE on a pin the engine does not own,
;   event on RD+ rising (EV_POL=1, EV_PC=sof): the mid-bit edge of the first preamble bit.
; The line coder delivers one bit per mid-bit edge, from the first preamble bit on, and completes a
; word in progress with zeros two bit times after the frame. The program stores 16-bit words from buffer
; word 0 and, once the line is silent (RD+ = RD- = 0, after the start of idle), pushes the number of
; words. The host then reads the words from the partner's memory: preamble 0x5555 x 3, 0xD555,
; then the frame bytes, two per word, first byte low (an odd last byte has a zero high byte).
.program eth10_rx_buf
idle:
    jmp idle                ; the event jumps to sof
sof:
    mem seek 0
word:
    in pins, 8              ; 8 decoded bits at a time: the 16-bit deserializer keeps 8 bits of slack
    in pins, 8              ;   for bit times without a tick (a fast sender)
    mem write               ; buffer word = ISR
    nop             [5]     ; check the line after the start of idle (at most 4.5 bit times)
    mov osr, pins           ; raw RD+ and RD-
    out x, 2
    jmp !x eof              ; both low: silence, the frame has ended
    jmp word
eof:
    mem tell                ; X = number of words
    mov isr, x
    push
    set event, 1            ; re-arm for the next frame
    jmp idle
