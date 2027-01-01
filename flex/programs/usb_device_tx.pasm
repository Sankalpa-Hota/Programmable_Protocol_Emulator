; Low-speed USB device, answering half. D+ = OUT_BASE = SET_BASE = SIDE_BASE, D- = OUT_BASE + 1.
; Configuration: OUT_RIGHT=1, SET_COUNT=2, SIDE_DIR=1 (side 3 drives both wires, side 0 releases them),
;   TX_MODE=2 (NRZI), TX_DIFF=1, STUFF_N=6, CRC_ON_OUT=1, POLY=0xA001, REL_START=1, one bit per tick,
;   timer in ticks, event = time-out (EV_SRC=1, EV_PC=have).
; Every answer starts with the same SYNC byte, so it goes out at once; the eight bit times it takes are
; used to choose between ACK, NAK and data. Data that the host did not acknowledge is sent again from the
; engine's own memory.
; From the host of the chip, per data packet: (PID << 8) + number of bytes, then the bytes, two per word, low first.
.program usb_device_tx
.side_set 2
    set event, 0    side 0
    set pins, 2     side 0  ; J
empty:                      ; nothing waits for an acknowledge
    ldi x, 0x80     side 0
    mov osr, x      side 0
    mem seek 0 own  side 0
    wait 1 irq 0    side 0
    out pins, 8     side 3  ; SYNC
    mov x, irq      side 3
    tst x, 2        side 3
    jmp c, ack      side 3
    jmp txempty, nak side 3
    pull            side 3
    mov isr, osr    side 3
    out y, 8        side 3  ; number of bytes
    out pins, 8     side 3  ; PID
    mem write own   side 3  ; keep a copy
    mov crc, ~null  side 3
word:                       ; flag 0: words come from the FIFO (and are kept), 1: from memory
    jmp !y tail     side 3
    jmp c, again    side 3
    pull            side 3
    mov isr, osr    side 3
    mem write own   side 3
send:
    out pins, 8     side 3
    jmp y-- odd     side 3
odd:
    jmp !y tail     side 3
    out pins, 8     side 3
    jmp y-- word    side 3
again:
    mem read own    side 3
    jmp send        side 3
tail:
    mov osr, ~crc   side 3
    out pins, 16    side 3
    set pins, 0     side 3 [1] ; SE0 for two bits
    set pins, 2     side 3  ; J, then release
    irq clear 2     side 0
    mark            side 0
    ldi y, 32       side 0  ; bit times to wait for the ACK: 7.5 + 16 and a margin
    set event, 1    side 0
    wait 1 irq 2    side 0
    set event, 0    side 0
    jmp empty       side 0
have:                       ; the last data packet was not acknowledged
    ldi x, 0x80     side 0
    mov osr, x      side 0
    mem seek 0 own  side 0
    wait 1 irq 0    side 0
    out pins, 8     side 3
    mov x, irq      side 3
    tst x, 2        side 3
    jmp c, ack      side 3  ; OUT or SETUP: the host has moved on, the packet is dropped
    mem read own    side 3
    set x, 0        side 3
    cmp x, 1        side 3  ; flag = 1
    out y, 8        side 3
    out pins, 8     side 3
    mov crc, ~null  side 3
    jmp word        side 3
ack:
    ldi x, 0xD2     side 3
    jmp hs          side 3
nak:
    ldi x, 0x5A     side 3
hs:
    mov osr, x      side 3
    out pins, 8     side 3
    set pins, 0     side 3 [1]
    set pins, 2     side 3
    jmp empty       side 0
