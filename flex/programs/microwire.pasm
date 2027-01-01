; Microwire EEPROM (93C46, 16-bit words). SIDE_BASE = SK, SET_BASE = CS, OUT_BASE = DI, IN_BASE = DO. 4 ticks per clock.
; Host word: kind (2 bits: 0 command only, 1 read, 2 write), then start bit, 2 bits operation, 6 bits address
; from bit 13 down; for a write the data word follows. To the host: the data read, or any word when a write is finished.
.program microwire
.side_set 1
.wrap_target
    pull block      side 0
    out x, 2        side 0
    set pins, 1     side 0 [1]
    set y, 8        side 0
command:
    out pins, 1     side 0 [1]
    jmp y-- command side 1 [1]
    jmp !x done     side 0
    sub x, 1        side 0
    jmp !x read     side 0
    pull block      side 0
    set y, 15       side 0
write:
    out pins, 1     side 0 [1]
    jmp y-- write   side 1 [1]
    nop             side 0          ; the clock falls before CS
    set pins, 0     side 0 [3]
    set pins, 1     side 0 [3]      ; DO: 0 while the cell is written
    wait 1 inpin 0  side 0
    jmp report      side 0
read:
    set y, 15       side 0
rbit:
    nop             side 1 [1]
    in pins, 1      side 0
    jmp y-- rbit    side 0
report:
    push block      side 0
done:
    set pins, 0     side 0 [3]
.wrap
