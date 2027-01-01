; ISO 7816-3 character transmitter (T = 0): start bit, 8 bits LSB first, even parity, guard time, and a repeat when
; the card pulls the line low in the guard time. 8 ticks per etu. Open drain through the pin direction (1 = low).
; OUT_BASE = SET_BASE = IN_BASE = JMP_PIN (counts 1), OUT_RIGHT, CRC_ON_OUT with POLY = 1: the CRC register is a
; parity bit. Host: the complement of each byte. The number of repeats comes back, one word per character.
.program iso7816_tx
    set pins, 0
    set pindirs, 0
.wrap_target
    pull block
    mov isr, osr            ; copy for a repeat
    set y, 0
again:
    mov osr, isr
    mov crc, ~null          ; seed 1: the result is the complement of the parity, as the direction needs it
    set pindirs, 1  [6]     ; start bit
    set x, 7
bit:
    out pindirs, 1  [6]
    jmp x-- bit
    mov osr, crc
    out pindirs, 1  [6]
    set pindirs, 0  [7]
    jmp pin good            ; 11 etu after the start edge: high = accepted
    mov y, ~y               ; y = y + 1
    jmp y-- inc
inc:
    mov y, ~y
    wait 1 inpin 0  [7]
    nop             [7]
    jmp again
good:
    nop             [7]
    mov isr, y
    push block
.wrap
