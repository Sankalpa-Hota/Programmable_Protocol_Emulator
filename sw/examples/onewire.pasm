; 1-Wire controller at standard speed: reset with presence detect, write byte and read byte, LSB first.
; Pins: DQ = SET_BASE = IN_BASE (SET_COUNT 1), open drain with an external pull-up: the program only switches
;   the direction (output low or released). Configuration: IN_RIGHT=1, OUT_RIGHT=1, CLKDIV + 1 = 50 at 50 MHz,
;   so one tick is 1 us. Long times use counted loops because the delay field goes up to 7.
; Host commands (bit 0 sent first): 1 = reset (pops 0 when a device answered, 1 when nobody did),
;   2 = read a byte (pops the byte), byte << 2 = write that byte.
.program onewire
    set pins, 0             ; the line is only ever driven low
    set pindirs, 0          ; released
.wrap_target
top:
    pull block
    out x, 1
    jmp !x cmd
    set pindirs, 1          ; reset pulse
    set x, 59
rlow:
    jmp x-- rlow    [7]     ; 480 us low
    set pindirs, 0          ; release
    set x, 7
rwait:
    jmp x-- rwait   [7]
    nop             [5]     ; sample about 70 us after the release
    in pins, 1              ; 0 = presence pulse
    push block
    set x, 50
rrec:
    jmp x-- rrec    [7]     ; rest of the 480 us recovery
    jmp top
cmd:
    out x, 1
    jmp !x wr
    set y, 7
rbit:
    set pindirs, 1  [5]     ; read slot: low 6 us
    set pindirs, 0  [7]     ; release
    nop
    in pins, 1              ; sample 15 us after the slot started
    set x, 6
rslot:
    jmp x-- rslot   [7]     ; rest of the slot
    jmp y-- rbit
    push block              ; the byte, first bit in bit 0
    jmp top
wr:
    set y, 7
wbit:
    out x, 1
    jmp !x w0
    set pindirs, 1  [5]     ; write 1: low 6 us
    set pindirs, 0
    set x, 7
w1rel:
    jmp x-- w1rel   [7]     ; released for the rest of the slot
    jmp y-- wbit
    jmp top
w0:
    set pindirs, 1          ; write 0: low for about 66 us
    set x, 7
w0low:
    jmp x-- w0low   [7]
    set pindirs, 0  [7]     ; release, recovery
    jmp y-- wbit
.wrap
