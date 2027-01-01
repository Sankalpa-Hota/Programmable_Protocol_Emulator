; EM4100 125 kHz tag: Manchester, 64 carrier periods per bit, counted on the reader's own carrier (SET TICK, RISE).
; Host, once: the 40-bit number as three words, 16, 16 and 8 bits (the last one in the upper half).
; The program makes the 9 header bits, the row and column parity and the stop bit, and repeats the 64 bits for ever.
; OUT_BASE = coil switch (OUT_COUNT 1), JMP_PIN = carrier, CRC_ON_IN, POLY 1 (one-bit CRC = parity). 1 = 0 then 1.
.program em4100_tag
    mem seek 0 own
    set y, 0
    call rows
    call rows
    call rows
    mem seek 10 own         ; over the empty rows: the column parity and the stop bit
    mov isr, null
    in y, 4
    in null, 1
    mem write own
    set tick, rise
.wrap_target
    mem seek 0 own
    set y, 11
    mov osr, ~null
    out null, 7
    jmp bit
row:
    mem read own    [3]
    out null, 11
bit:
    out x, 1
    mov pins, ~x    [7]
    nop             [7]
    nop             [7]
    nop             [7]
    mov pins, x     [7]
    nop             [7]
    nop             [7]
    jmp !osre more
    jmp y-- row
.wrap
more:
    nop             [4]
    jmp bit
rows:
    pull block
r1:
    mov isr, null
    mov crc, null
    out x, 4
    in x, 4
    in crc, 1
    mem write own
    xor y, x
    jmp !osre r1
    ret
