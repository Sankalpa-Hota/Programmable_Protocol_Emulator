; AVR in-system programmer: takes the chip into programming mode by itself (reset, 20 ms, "programming enable", looks
; for the echo 0x53, tries again if it is missing) and then exchanges 32-bit instructions with the host.
; SIDE_BASE = SCK, OUT_BASE = MOSI, IN_BASE = MISO, SET_BASE = RESET. 4 ticks per bit.
; To the host: one word when the chip has answered, then two words for every two words sent.
.program avr_isp
.side_set 1
again:
    set pins, 1     side 0 [3]
    set pins, 0     side 0
    ldi y, 20       side 0
w1:
    ldi x, 255      side 0
w2:
    jmp x-- w2      side 0 [3]
    jmp y-- w1      side 0
    mem seek 0 own  side 0
    mem read own    side 0
    call word       side 0
    mov osr, null   side 0
    call word       side 0
    mov osr, isr    side 0
    out x, 8        side 0
    ldi y, 0x53     side 0
    jmp x!=y again  side 0
.wrap_target
    push block      side 0
    pull block      side 0
    call word       side 0
.wrap
word:
    set y, 15       side 0
bit:
    out pins, 1     side 0 [1]
    in pins, 1      side 1
    jmp y-- bit     side 1
    ret             side 0
.data
    .word 0xAC53
