; ARINC 429 receiver, 100 kbit/s: 32-bit words, return to zero on two wires (A = 1, B = 0), separated by 4 bit times
; of silence. Only words with 32 bits and odd parity go to the host, low half first.
; IN_BASE = A, B = A + 1, one tick = 0.2 us, timer in ticks, IN_RIGHT.
.program arinc429_rx
.wrap_target
top:
    set y, 0                ; bits so far + 64 for every 1
    mov isr, null
    mem seek 0 own
idle:
    mov x, pins
    tst x, 3
    jmp c, bit
    ldi x, 125              ; 25 us without a bit: end of the word
    cmp x, timer
    jmp !c, idle
    jmp !y idle
    ldi x, 127
    and y, x
    ldi x, 96               ; 32 bits, odd number of ones
    jmp x!=y top
    mem seek 0 own
    mem read own
    mov isr, osr
    push block
    mem read own
    mov isr, osr
    push block
    jmp top
bit:
    in x, 1
    add y, 1
    tst x, 1
    jmp !c, half
    ldi x, 64
    add y, x
half:
    tst y, 15
    jmp c, end
    mem write own
    mov isr, null
end:
    wait 0 inpin 0
    wait 0 inpin 1
    mark
    jmp idle
.wrap
