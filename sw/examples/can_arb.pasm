; CAN-style data frame sender with arbitration (11-bit identifier) to an external transceiver: plain NRZ through
; the line coder,
; bit stuffing after five equal bits of either value and the CRC-15 done in hardware, one bit per tick.
; Pins: TX = OUT_BASE = SET_BASE (SET_COUNT 1). JMP_PIN = RX from the transceiver, read for the ACK.
; Arbitration: can_arb_watch on another engine compares TX and RX at every sample point and pulls a LOST pin
;   low when this node sent recessive and the bus was dominant. LOST is this engine's event pin (EV_POL=0,
;   EV_PC=lost): the event clears the serializer at once, the program drives recessive and waits for the next
;   frame. Frames with no data bytes leave nothing behind in the TX FIFO when arbitration is lost.
; Configuration: TX_MODE=1 (serial), STUFF_N=5, STUFF_ANY=1, OUT_RIGHT=0 (MSB first), CRC_ON_OUT=1,
;   POLY=0x4CD1 (CRC-15 polynomial 0x4599 reflected), CLKDIV + 1 = clocks per bit (49 for 1 Mbit/s at 50 MHz).
; The stuffing stops where CAN stops it: the CRC delimiter and everything after it are raw writes, which wait
;   for the coder to drain, set the level directly and reset the run counter.
; Host, per frame: push the number of data byte pairs, then 1 if the byte count is odd else 0, then
;   (SOF, identifier, RTR, IDE, r0) left-justified as (identifier << 4) | (RTR << 3) | (IDE << 2) | (r0 << 1),
;   then DLC << 12, then the data two bytes per word (first byte high), an odd last byte as byte << 8.
;   Two bytes per word keep the 4-word FIFO ahead of the line at 1 Mbit/s through the host port.
; IRQ flag 0 is set when the receiver acknowledged, flag 1 when the ACK slot stayed recessive.
.program can_arb
    set pins, 1             ; bus idle: recessive
.wrap_target
top:
    pull block              ; number of byte pairs
    mov x, osr
    pull block              ; 1 if one more byte follows the pairs
    mov y, osr
    mov crc, null           ; CRC-15 starts at 0
    pull block
    out pins, 15            ; SOF, identifier, RTR, IDE, r0: stuffed and fed to the CRC
    pull block
    out pins, 4             ; DLC
pair:
    jmp !x odd
    pull block
    out pins, 16            ; two data bytes
    jmp x-- pair
odd:
    jmp !y crc_out
    pull block
    out pins, 8             ; the last data byte
crc_out:
    mov osr, ::crc          ; the reflected register holds the CRC bit-reversed: reverse it back
    out pins, 15            ; CRC-15, MSB first
    set pins, 1             ; CRC delimiter (recessive), sent when the last CRC bit has left
    nop                     ; ACK slot: a receiver pulls the bus dominant
    jmp pin noack           ; end of the slot: still recessive means nobody acknowledged
    irq set 0
    jmp eof
noack:
    irq set 1
eof:
    set pins, 1     [7]     ; ACK delimiter, end of frame and intermission: recessive
.wrap
lost:
    set pins, 1             ; arbitration lost: recessive from now on
    set event, 1            ; re-arm the vector for the next frame
    jmp top
