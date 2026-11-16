; CAN-style data frame receiver (11-bit identifier): clock recovery, destuffing and the CRC-15 check in the
; line coder, the acknowledge bit driven by the program.
; Pins: RX = IN_BASE = EV_PIN = OUT_BASE = SET_BASE (SET_COUNT 1): the same bus pin, driven open-drain style
;   (the engine owns it and writes 1 except in the ACK slot).
; Configuration: TX_MODE=1 (serial), STUFF_N=5, STUFF_ANY=1, RX_SYNC=1, RX_CODE=1, IN_RIGHT=0, CRC_ON_IN=1,
;   POLY=0x4CD1, CLKDIV + 1 = clocks per bit, event on the falling edge (EV_POL=0, EV_PC=sof), OUT_PHASE=1
;   (pin writes take effect at the bit boundary, so the ACK fills the whole ACK slot).
; To the host, per frame: (SOF, identifier, RTR, IDE, r0) as 15 bits in arrival order, first bit in bit 0;
;   then the DLC as a number; then the data two bytes per word in arrival order (first byte in bits 15..8,
;   each byte first bit in its lowest bit; an odd last byte alone in bits 7..0); then the CRC register
;   (0 when the frame and its CRC are intact); IRQ flag 0. The host reverses the bit order of each field.
.program can_rx
    set pins, 1             ; release the bus
idle:
    jmp idle                ; the event jumps to sof on the start-of-frame edge
sof:
    mov crc, null
    in pins, 15             ; SOF, identifier, RTR, IDE, r0 (destuffed)
    push block
    in pins, 4              ; DLC, first-received (most significant) bit in bit 0
    mov osr, ::isr          ; reversed: the DLC is now the top 4 bits of the OSR, MSB first
    out x, 4                ; x = DLC as a number, for the byte loop
    mov isr, x
    push block
loop:
    jmp !x tail
    in pins, 8              ; one data byte
    jmp x-- second
second:
    jmp !x last             ; an odd last byte goes alone
    in pins, 8
    push block
    jmp x-- loop
last:
    push block
tail:
    in pins, 14             ; CRC bits 1 to 14; completes one tick after bit 14 is sampled (mid bit 15)
    set pins, 0             ; runs mid CRC delimiter: with OUT_PHASE the bus goes dominant at the ACK slot's start
    set pins, 1             ; runs mid ACK slot: released at the slot's end (start of the ACK delimiter)
    in pins, 1              ; CRC bit 15, waiting in the decoder since it was sampled
    mov isr, crc            ; the register is fed only by IN, so it holds the residue: 0 when all matched
    push block
    irq set 0               ; frame complete
    set event, 1    [7]     ; re-arm for the next frame; the end of frame has no edges
    jmp idle
