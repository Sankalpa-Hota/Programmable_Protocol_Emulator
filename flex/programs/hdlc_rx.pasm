; HDLC receiver, synchronous clock: finds flags, removes stuffed zeros, reports the frame check residue.
; IN_BASE = JMP_PIN = data, IN_BASE + 1 = clock (sampled at its rising edge). IN_RIGHT, AUTOPUSH at 8,
; CRC_ON_IN, POLY 0x8408. Host gets the bytes one per word, then 0xFFFF - bits left over, then the CRC register.
.program hdlc_rx
flag:
    mov crc, ~null
    mov isr, null
.wrap_target
ones:
    set x, 5
bit:
    wait 1 edge 1
    jmp pin one
    jmp !x ones             ; a zero after five ones is stuffing: drop it
    in null, 1
    jmp ones
one:
    jmp x-- take            ; one of the first five ones in a row
    wait 1 edge 1           ; the sixth: a flag if a zero follows
    jmp pin abort
    mov x, %isr             ; the flag's first six bits (0 and five ones) are in the ISR and in the CRC
    mov isr, ~x
    push block              ; 0xFFFF - bits left over: no data word looks like this
    mov isr, crc
    push block
    jmp flag
take:
    in pins, 1
    jmp bit
abort:
    wait 0 inpin 0
    jmp flag
.wrap
