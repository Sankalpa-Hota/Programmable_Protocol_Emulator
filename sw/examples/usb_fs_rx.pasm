; Full-speed USB packet receiver (12 Mbit/s), up to 64 data bytes: clock recovery, NRZI decode and
; de-stuffing in the line coder, CRC16 checked on the chip. The line is faster than the host port, so the
; packet goes into the engine's own memory and is handed to the host after its end.
; Pins: D- = IN_BASE = EV_PIN, D+ = IN_BASE + 1. The engine drives no pin.
; Full speed: idle J is D+ = 1, D- = 0; a packet starts with J to K, the rising edge of D-.
; Configuration: TX_MODE=2 (NRZI), STUFF_N=6, STUFF_ANY=0, RX_SYNC=1, RX_CODE=1, IN_RIGHT=1, CRC_ON_IN=1,
;   POLY=0xA001, one bit per tick (CLKDIV = 4 at 60 MHz: five clocks per bit), OUT_BASE on a pin the engine
;   does not own, event on D- rising (EV_POL=1, EV_PC=sop).
; To the host, per packet: 1 if the last data word holds one byte (in its low half), else 0; the CRC16
;   register (0xB001 when the data and its CRC16 arrived intact, 0xFFFF for a packet without data); the
;   number of words; the words: (PID << 8) | SYNC, then the bytes after the PID, two per word, low byte
;   first. Then IRQ flag 0 is set and the next packet can come.
.program usb_fs_rx
idle:
    jmp idle                ; the event jumps to sop on the first K
sop:
    set y, 3                ; mask for D+ and D-
    mem seek 0 own
    in pins, 16             ; SYNC and PID
    tst y, pins             ; one bit later: both low is SE0, the end of the packet
    mem write own
    mov crc, ~null          ; CRC16 over the data bytes and the received CRC16
loop:
    jmp !c even
    in pins, 8
    tst y, pins
    jmp !c odd
    in pins, 8
    tst y, pins
    mem write own
    jmp loop
odd:
    mov x, crc              ; keep the residue before the padding feeds the CRC
    in null, 8
    mem write own
    set y, 1
    jmp send
even:
    mov x, crc
    set y, 0
send:
    mov isr, y
    push block
    mov isr, x
    push block
    mem tell                ; X = 192 + number of words
    ldi y, 192
    sub x, y
    mov isr, x
    push block
    sub x, 1
    mem seek 0 own
next:
    mem read own
    mov isr, osr
    push block
    jmp x-- next
    irq set 0               ; packet complete
    set event, 1            ; re-arm for the next packet
    jmp idle
