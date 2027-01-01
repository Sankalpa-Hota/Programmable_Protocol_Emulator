; S/PDIF (IEC 60958) transmitter, 16-bit stereo: biphase mark, preambles B, M and W, 192-frame blocks, even parity.
; 16 clocks per bit: 48 kHz from a 49.152 MHz clock. OUT_BASE = SET_BASE = IN_BASE = output (counts 1), OUT_RIGHT,
; CRC_ON_OUT, POLY 1 (parity). Host: samples, left first. Channel status 0 (consumer, PCM).
.program spdif_tx
    mov isr, null           ; ISR: subframes left in the block
    mov crc, null
    set pins, 0
.wrap_target
    set pins, 1             ; preamble: 1 1 1 0 ...; the parity bit has left the line at 0
    mov x, isr
    jmp !x block
    sub x, 1
    mov isr, x
    tst x, 1
    jmp !c, right
    nop             [7]     ; M: 1 1 1 0 0 0 1 0
    nop             [7]
    nop
    set pins, 0     [7]
    nop             [7]
    nop             [7]
    set pins, 1     [6]
    jmp data
right:                      ; W: 1 1 1 0 0 1 0 0
    nop             [7]
    nop             [7]
    nop
    set pins, 0     [7]
    nop             [7]
    set pins, 1     [7]
    set pins, 0     [6]
    jmp data
block:                      ; B: 1 1 1 0 1 0 0 0
    ldi x, 191
    add x, x
    add x, 1
    mov isr, x
    nop             [7]
    nop             [7]
    nop
    set pins, 0     [7]
    set pins, 1     [7]
    set pins, 0     [7]
    nop             [6]
    jmp data
data:
    set pins, 0     [4]
    mov osr, null
    set y, 7
    call bits               ; 4 auxiliary bits, 4 low bits of a 20-bit sample
    pull block
    set y, 15       [2]
    call bits
    mov osr, null
    set y, 2        [2]
    call bits               ; valid, user, channel status
    mov osr, crc
    set y, 0        [2]
    call bits               ; parity
    nop             [4]
.wrap
bits:
    mov pins, ~pins         ; every bit starts with a change
    out x, 1        [5]
    jmp !x zero
    mov pins, ~pins         ; a 1 has another one in the middle
join:
    jmp y-- again
    ret
again:
    jmp bits        [5]
zero:
    jmp join
