; MDIO controller for Ethernet PHYs (IEEE 802.3 clause 22), 2.5 MHz. SIDE_BASE = MDC, OUT_BASE = SET_BASE = IN_BASE = MDIO.
; 4 ticks per clock. Host: 01, operation (01 write, 10 read), PHY (5), register (5), then 10 for a write and 00 for a read;
; for a write the data word follows. To the host: the data read.
.program mdio_ctrl
.side_set 1
.wrap_target
    pull block      side 0
    set pins, 1     side 0
    set pindirs, 1  side 0
    set y, 31       side 0
preamble:
    nop             side 0 [1]
    jmp y-- preamble side 1 [1]
    set y, 13       side 0
command:
    out pins, 1     side 0 [1]
    jmp y-- command side 1 [1]
    out x, 2        side 0
    jmp !x read     side 0
    set pins, 1     side 0 [1]
    nop             side 1 [1]
    set pins, 0     side 0 [1]
    pull block      side 1
    set y, 15       side 1
write:
    out pins, 1     side 0 [1]
    jmp y-- write   side 1 [1]
    jmp end         side 0
read:
    set pindirs, 0  side 0 [1]
    nop             side 1 [1]
    set y, 15       side 0 [1]
    nop             side 1 [1]
    nop             side 0 [1]
rbit:
    in pins, 1      side 1 [1]      ; the level before this rising edge
    jmp y-- rbit    side 0 [1]
    push block      side 0
end:
    set pindirs, 0  side 0
.wrap
