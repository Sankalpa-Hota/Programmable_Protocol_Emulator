; UART receiver, 8N1, LSB first, 8 ticks per bit (same CLKDIV as uart_tx).
; Configuration: IN_BASE = JMP_PIN = RX pin, IN_RIGHT=1.
; Each received byte is pushed as 0x00..0xFF (right-justified by the hardware).
; The receiver first waits for an idle (high) line, so a line that is low at power-up or while the
; transmitter is being set up is not mistaken for a start bit.
; A framing error (stop bit low) raises IRQ flag 0 and waits for the line to go idle.
.program uart_rx
    wait 1 inpin 0          ; the line must be idle (high) once before any start bit is trusted
.wrap_target
start:
    wait 0 inpin 0          ; start bit begins (falling line)
    ldi x, 7        [7]     ; wait into the middle of bit 0:
    nop             [2]     ;   the first IN runs 12 ticks after the edge = 1.5 bit times
bit:
    in pins, 1      [6]     ; sample in the middle of the bit; 8 ticks per loop
    jmp x-- bit
    jmp pin good            ; middle of the stop bit: must be high
    irq set 0               ; framing error
    wait 1 inpin 0          ; wait for idle before looking for the next start bit
    mov isr, null           ; drop the bad byte
    jmp start
good:
    push block              ; deliver the byte
.wrap
