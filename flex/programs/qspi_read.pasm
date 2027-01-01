; Quad SPI flash, fast read quad I/O (0xEB): command on IO0, address and mode on four wires, 4 dummy clocks, data on
; four wires. OUT_BASE = SET_BASE = IN_BASE = IO0..IO3, SIDE_BASE = CS, SCK = CS + 1. 4 ticks per clock.
; AUTOPULL, AUTOPUSH (16), MSB first. Host: 0xEB << 8 | words - 1, address bits 23..8, address bits 7..0 << 8 | mode.
.program qspi_read
.side_set 2
.wrap_target
    mov pins, ~null side 1
    set pindirs, 15 side 1
    set y, 7        side 1
command:
    out pins, 1     side 0 [1]
    jmp y-- command side 2 [1]
    out x, 8        side 0
    set y, 7        side 0
address:
    out pins, 4     side 0 [1]
    jmp y-- address side 2 [1]
    set pindirs, 0  side 0
    set y, 3        side 0
dummy:
    nop             side 2 [1]
    jmp y-- dummy   side 0 [1]
word:
    set y, 3        side 0
nibble:
    in pins, 4      side 2 [1]
    jmp y-- nibble  side 0 [1]
    jmp x-- word    side 0
.wrap
