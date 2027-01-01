; Four servo outputs from one engine: 1 to 2 ms pulses, one after the other in 5 ms slots, 50 Hz each, repeated
; from memory until the host sends four new widths. One tick = 1 us, timer in ticks. OUT_BASE = first servo, OUT_COUNT 4.
; Host: four words, pulse widths in us.
.program servo4
top:
    jmp txempty, go
    mem seek 0 own
    set x, 3
load:
    pull block
    mov isr, osr
    mem write own
    jmp x-- load
go:
    mem seek 4 own
    mem read own
    mov isr, osr            ; 5000 us
    mem seek 0 own
    set y, 1
channel:
    mark
    mem read own
    mov x, osr
    sub x, 2
    mov pins, y
high:
    jmp x-- high
    mov pins, null
slot:
    mov x, timer
    cmp x, isr
    jmp c, slot
    add y, y
    tst y, 15
    jmp c, channel
    jmp top
.data
    .word 1500
    .word 1500
    .word 1500
    .word 1500
    .word 4996              ; the slot, less the loop around it
