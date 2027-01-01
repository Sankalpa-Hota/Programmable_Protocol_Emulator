; NES / SNES gamepad reader: polls 60 times a second and tells the host only when a button has changed.
; One tick = 1 us. SET_BASE = LATCH, CLOCK = LATCH + 1, IN_BASE = DATA (0 = pressed), IN_RIGHT.
; Host, once: number of buttons - 1 (7 or 15). To the host: 1 = pressed, the last button in bit 15.
.program nes_pad
    pull block
    mov isr, osr
    mem seek 0 own
    mem write own
    mov osr, null
.wrap_target
top:
    mov y, osr              ; the last state
    mem seek 0 own
    mem read own
    mov x, osr
    mov isr, ~null
    set pins, 1     [7]     ; latch, 12 us
    nop             [3]
    set pins, 0     [5]
bit:
    in pins, 1
    set pins, 2     [5]
    set pins, 0     [3]
    jmp x-- bit
    mov x, ~isr
    mov isr, x
    mov osr, x
    jmp x!=y new
    jmp rest
new:
    push noblock
rest:
    set y, 7
r1:
    ldi x, 254
r2:
    jmp x-- r2      [7]
    jmp y-- r1
.wrap
