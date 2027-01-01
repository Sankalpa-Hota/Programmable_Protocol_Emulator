; Wiegand card reader: a pulse on D0 is a 0, on D1 a 1, any number of bits; a pause ends the card number.
; IN_BASE = D0, D1 = D0 + 1, one tick = 1 us, timer in ticks, MSB first, AUTOPUSH (16).
; Host, once: the pause in us, an odd number. To the host: 16 bits per word, the rest, then the number of bits.
.program wiegand_rx
    pull block              ; OSR: the pause; its lowest bit is the 1 that goes into the ISR
top:
    set y, 0
.wrap_target
idle:
    mov x, pins
    tst x, 1
    jmp !c, zero
    tst x, 2
    jmp !c, one
    jmp !y idle
    mov x, timer
    cmp x, osr
    jmp c, idle
    jmp !isr, count
    push block
count:
    mov isr, y
    push block
    jmp top
zero:
    in null, 1
    jmp next
one:
    in osr, 1
next:
    add y, 1
    wait 1 inpin 0
    wait 1 inpin 1
    mark
.wrap
