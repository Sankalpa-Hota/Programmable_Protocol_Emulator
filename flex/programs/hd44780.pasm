; HD44780 character display, 4-bit bus. OUT_BASE = D4..D7, RS = D4 + 4, SIDE_BASE = E. One tick = 1 us.
; Host word: bit 15 = slow (5 ms after each half: set-up and clear), then RS and the high half (5 bits), RS and the
; low half (5 bits).
.program hd44780
.side_set 1
.wrap_target
    pull block      side 0
    out x, 1        side 0
    mov isr, x      side 0
    set y, 1        side 0
half:
    out pins, 5     side 0
    nop             side 1
    mov x, isr      side 0
    jmp !x short    side 0
    ldi x, 157      side 0
    add x, x        side 0
    add x, x        side 0
    add x, x        side 0
    jmp hold        side 0
short:
    set x, 10       side 0          ; 44 us
hold:
    jmp x-- hold    side 0 [3]
    jmp y-- half    side 0
.wrap
