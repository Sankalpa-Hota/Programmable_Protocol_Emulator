; Stepper motor driver: step and direction with a linear ramp up, a run at full speed and a ramp down, planned here.
; SET_BASE = STEP, OUT_BASE = DIR. CLKDIV 0, timer in clocks, MSB first.
; Host, per move: direction << 15 | steps, first interval, shortest interval (clocks). The interval changes by 15 clocks per step.
.program stepper
top:
    pull block
    out pins, 1
    out y, 15
    mem seek 0 own
    pull block
    mov isr, osr
    mem write own           ; 0: interval
    mov isr, null
    mem write own           ; 1: steps of the ramp so far
    pull block
    mov isr, osr
    mem write own           ; 2: shortest interval
step:
    jmp !y top
    sub y, 1
    mark
    set pins, 1
    mem seek 0 own
    mem read own
    mov isr, osr
    mem read own
    mov x, osr
    cmp y, x                ; fewer steps left than the ramp took: slow down
    jmp c, slower
    mem read own
    mov x, isr
    sub x, 15
    cmp x, osr
    jmp c, hold
    mem seek 0 own
    mov isr, x
    mem write own
    mem read own
    mov x, osr
    add x, 1
    mov isr, x
    mem seek 1 own
    mem write own
    jmp hold
slower:
    mov x, isr
    add x, 15
    mov isr, x
    mem seek 0 own
    mem write own
hold:
    set pins, 0
    mem seek 0 own
    mem read own
rest:
    mov x, timer
    cmp x, osr
    jmp c, rest
    jmp step
