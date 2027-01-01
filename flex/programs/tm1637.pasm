; TM1637 LED display driver: two open-drain wires, LSB first, start and stop as in I2C but no address.
; SIDE_BASE = CLK (SIDE_DIR: 1 = low), OUT_BASE = SET_BASE = JMP_PIN = DIO, OUT_RIGHT, pin values 0.
; Host word: byte, bit 8 = last byte of the frame. No answer from the display sets IRQ flag 0.
.program tm1637
.side_set 1
.wrap_target
    pull block      side 0
    set pindirs, 1  side 0 [1]      ; start
byte:
    mov osr, ~osr   side 1
    set y, 7        side 1
bit:
    nop             side 1
    out pindirs, 1  side 1 [1]
    jmp y-- bit     side 0 [2]
    nop             side 1
    set pindirs, 0  side 1 [2]
    jmp pin, silent side 0 [2]
next:
    out x, 1        side 1
    jmp !x stop     side 1
    pull block      side 1
    jmp byte        side 1
silent:
    irq set 0       side 0
    jmp next        side 1
stop:
    set pindirs, 1  side 1 [2]
    nop             side 0 [2]
    set pindirs, 0  side 0 [3]
.wrap
