; SPI controller, mode 0 (CPOL=0, CPHA=0), 8-bit words, MSB first, 4 ticks per SCK period.
; Pins: SIDE_BASE = SCK, OUT_BASE = MOSI, IN_BASE = MISO, SET_BASE = CS (SET_COUNT 1).
; Configuration: OUT_RIGHT=0, PULL_THRESH=8 (host writes bytes as 0x00..0xFF), IN_RIGHT=0.
; Host protocol: push (number of bytes - 1), then the bytes. One RX word per byte comes back.
.program spi_controller_mode0
.side_set 1
.define IDLE 0
.define ACT 1
    set pins, 1         side IDLE       ; CS high, SCK idle
start:
    pull block          side IDLE       ; frame header: byte count - 1
    out x, 8            side IDLE       ; (OSR is left-justified, so take the 8 header bits)
    set pins, 0         side IDLE       ; CS low
byte:
    pull block          side IDLE
    ldi y, 7            side IDLE
bit:
    out pins, 1         side IDLE [1]   ; MOSI changes while SCK is idle (CPHA=0: data before the first edge)
    in pins, 1          side ACT        ; leading edge: sample MISO
    jmp y-- bit         side ACT
    push block          side IDLE       ; received byte (8 bits, right-justified for shift-left)
    jmp x-- byte        side IDLE
    set pins, 1         side IDLE  [1]  ; CS high
    jmp start           side IDLE
