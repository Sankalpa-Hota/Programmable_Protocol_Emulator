; SPI target (peripheral), mode 0, 8-bit words, MSB first. The chip is the device, an outside
; controller drives CS, SCK and MOSI.
; Pins: IN_BASE = MOSI, IN_BASE+1 = SCK, IN_BASE+2 = CS, JMP_PIN = CS, OUT_BASE = MISO (owned).
; Configuration: OUT_RIGHT=0, PULL_THRESH=8, IN_RIGHT=0 (no autopull / autopush).
; Host: push response bytes (0x00..0xFF) ahead of time; received bytes come back one per word.
; When the host has no response ready the device answers 0xFF. Edges are seen 3-4 clocks after
; they happen, so SCK must stay below about f_clk / 24.
.program spi_target_mode0
start:
    wait 0 inpin 2          ; frame starts when CS goes low
    ldi x, 255
    mov x, ::x              ; X = 0xff00: the filler byte, left-justified like a pulled byte
byte:
    pull noblock            ; next response byte, or the filler when the FIFO is empty
    ldi y, 7
bit:
    out pins, 1             ; MISO valid before the rising edge
    wait 1 edge 1           ; SCK rises: sample MOSI
    in pins, 1
    wait 0 edge 1           ; SCK falls
    jmp y-- bit
    push noblock            ; deliver the byte (dropped if the host let the RX FIFO fill)
    jmp pin start           ; CS high: frame finished
    jmp byte
