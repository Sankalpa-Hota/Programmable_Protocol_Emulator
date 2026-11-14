; Plain NRZ frame receiver through the line coder: the falling edge of the start bit fires the pin event,
; clock recovery re-phases on every edge, 16 data bits come out of the deserializer, one word per frame.
; Pins: RX = IN_BASE = EV_PIN. OUT_BASE on a pin the engine does not own.
; Configuration: TX_MODE=1 (serial), STUFF_N=0, RX_SYNC=1, RX_CODE=1, IN_RIGHT=0, CLKDIV + 1 = clocks per bit,
;   event on the falling edge (EV_POL=0, EV_PC=sof).
.program nrz_rx
idle:
    jmp idle                ; the event jumps to sof
sof:
    in pins, 1              ; the start bit
    in pins, 16             ; data; the shift pushes the start bit out of the 16-bit ISR
    mov isr, ::isr          ; the first-received bit arrives in bit 0: reverse for MSB first
    push block
    set event, 1            ; re-arm for the next frame
    jmp idle
