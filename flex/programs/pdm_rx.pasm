; PDM microphone: makes the clock and does the first stage of the decimation filter: two running sums per bit
; (X = sum of the bits, Y = sum of X), one output per 64 bits. The host takes y[n] - 2 y[n-1] + y[n-2] (mod 65536)
; and has a sinc2 filter. 16 ticks per bit. SIDE_BASE = CLK, JMP_PIN = DATA, timer in ticks.
; Host, once: 64 bits in ticks, less one bit.
.program pdm_rx
.side_set 1
    pull block      side 0
    set x, 0        side 0
    set y, 0        side 0
    mark            side 0
    jmp bit         side 0
emit:
    mark            side 0
    mov isr, y      side 0
    push noblock    side 0
bit:
    jmp pin, one    side 1
    nop             side 1
    jmp sum         side 1
one:
    add x, 1        side 1 [1]
sum:
    add y, x        side 1
    mov isr, x      side 1 [3]
    mov x, timer    side 0 [1]
    cmp x, osr      side 0
    mov x, isr      side 0
    jmp !c, emit    side 0
    jmp bit         side 0 [2]
