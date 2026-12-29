; Shared memory on a Z80 bus: MREQ, RD, WR (low active) and the two lowest address lines, 4 bytes in the engine's own
; memory; the WAIT line holds the processor while the engine looks the byte up. CLKDIV 0; for a 2.5 MHz Z80.
; OUT_BASE = D0 (OUT_COUNT 8), SET_BASE = WAIT, IN_BASE = MREQ, then RD, WR, A0, A1, so that D0 is pin IN_BASE + 5.
; To the host: address << 8 | byte for every write.
.program z80_memory
idle:
    mov pindirs, null
    set pins, 1
.wrap_target
loop:
    mov osr, pins           ; pins and data at the same moment
    mov x, osr
    tst x, 1
    jmp c, loop
    tst x, 2
    jmp !c, read
    tst x, 4
    jmp c, loop
    call find               ; write
    in x, 8
    out null, 3
    out x, 8
    in x, 8
    mov osr, isr
    mem write own           ; the upper half holds the address, reads use the lower half
    mov isr, osr
    push block
    wait 1 inpin 2
.wrap
read:
    set pins, 0
    call find
    mem read own
    mov pins, osr
    mov pindirs, ~null
    set pins, 1
    wait 1 inpin 1
    jmp idle
find:
    shr x, x
    shr x, x
    shr x, x
    and x, 3
    ldi y, 192
    or x, y
    mem seek x own
    and x, 3
    ret
.data
    .word 0xC3
    .word 0x5A
    .word 0x00
    .word 0xFF
