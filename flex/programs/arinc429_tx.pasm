; ARINC 429 transmitter: 32-bit words, bipolar return to zero on two pins (bit 1: A pulse, bit 0: B pulse),
; 10 ticks per bit, at least 4 bit times between words. SET_BASE = A, B = A + 1. OUT_RIGHT, AUTOPULL (16).
; Host: two FIFO words per ARINC word, low half first, parity already in bit 31.
.program arinc429_tx
.wrap_target
    set y, 31
bit:
    out x, 1
    jmp !x zero
    set pins, 1     [3]
    jmp low
zero:
    set pins, 2     [4]
low:
    set pins, 0     [1]
    jmp y-- bit
    set x, 4
gap:
    jmp x-- gap     [7]
.wrap
