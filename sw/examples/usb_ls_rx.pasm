; Low-speed USB packet receiver (1.5 Mbit/s): clock recovery, NRZI decode and de-stuffing in the line
; coder, CRC16 checked on the chip, end of packet found by the program.
; Pins: D+ = IN_BASE = EV_PIN, D- = IN_BASE + 1 = pin 5 (the WAIT below names it). The engine drives no pin.
; Configuration: TX_MODE=2 (NRZI), STUFF_N=6, STUFF_ANY=0, RX_SYNC=1, RX_CODE=1, IN_RIGHT=1, OUT_RIGHT=1,
;   AUTOPUSH=1, PUSH_THRESH=0 (16), CRC_ON_IN=1, POLY=0xA001, one bit per tick (CLKDIV + 1 + CLKFRAC/16 =
;   f_clk / 1.5 MHz), OUT_BASE on a pin the engine does not own, event on D+ rising (EV_POL=1, EV_PC=sop).
; Low speed: idle J is D+ = 0, D- = 1; a packet starts with J to K, the rising edge of D+.
; To the host, per packet: (PID << 8) | SYNC, then the bytes after the PID two per word (first byte low),
;   then the number of bits in the last data word's ISR before padding (0 or 8: 8 means its high byte
;   is padding), then the CRC16 register (0xB001 when the data and its CRC16 arrived intact); IRQ flag 0.
.program usb_ls_rx
idle:
    jmp idle                ; the event jumps to sop on the first K
sop:
    in pins, 8              ; SYNC (decoded: 0x80)
    in pins, 8              ; PID; the autopush sends (PID << 8) | SYNC
    mov osr, pins           ; raw D+ and D- one bit after the PID
    mov crc, ~null          ; CRC16 over the data bytes and the received CRC16
    jmp test
byte:
    in pins, 8              ; one byte; every second one completes a word (autopush)
    mov osr, pins           ; raw D+ and D- one bit after the byte
test:
    out x, 2
    jmp !x eop              ; both low: SE0, end of packet
    jmp byte
eop:
    mov x, crc              ; keep the residue before the padding below feeds the CRC
    mov y, %isr             ; bits of an unfinished word
    jmp !y whole
    in null, 8              ; pad the odd last byte; the autopush sends it
whole:
    mov isr, y
    push
    mov isr, x
    push
    irq set 0               ; packet complete
    wait 1 pin 5            ; J (D- high) after the SE0
    set event, 1            ; re-arm for the next packet
    jmp idle
