; Quadrature decoder, four counts per cycle. IN_BASE = A, IN_BASE + 1 = B. The count is X, which the host can
; read at any time (register X). Must be loaded at address 0: MOV PC jumps into the table {old BA, new BA}.
.program quadrature
    jmp same                ; 00 -> 00
    jmp up                  ; 00 -> 01
    jmp down                ; 00 -> 10
    jmp same
    jmp down                ; 01 -> 00
    jmp same
    jmp same
    jmp up                  ; 01 -> 11
    jmp up                  ; 10 -> 00
    jmp same
    jmp same
    jmp down                ; 10 -> 11
    jmp same
    jmp down                ; 11 -> 01
    jmp up                  ; 11 -> 10
.wrap_target
same:
    mov isr, null           ; also table entry 15
    in osr, 2
    in pins, 2
    mov osr, isr
    mov pc, isr
down:
    jmp x-- same
.wrap
up:
    mov x, ~x
    jmp x-- up2
up2:
    mov x, ~x
    jmp same
start:
    mov osr, pins
    jmp same
