; SPI target (peripheral), mode 0, 8-bit words, MSB first. The chip is the device; an outside
; controller drives CS, SCK and MOSI.
; Pins: IN_BASE = MOSI, IN_BASE+1 = SCK, IN_BASE+2 = CS, OUT_BASE = MISO (owned).
; Configuration: OUT_RIGHT=0, PULL_THRESH=8, IN_RIGHT=0 (no autopull / autopush).
; Pin-event vector: EV_PIN = CS, EV_POL = 1 (CS rising ends the frame), EV_PC = label 'start'.
; OUT_COUNT = 1 (MOV PINS presents one bit). A reply bit is consumed only after its clock edge,
; so after an aborted frame %osr tells whether the current byte was partly sent (dropped) or not
; sent at all (kept for the next frame).
;   Whatever the engine is doing when CS rises (even waiting for an SCK edge that never comes),
;   it jumps to 'start'; partial bits of an incomplete byte are dropped by the hardware.
; Host: push reply bytes (0x00..0xFF) ahead of time; received bytes come back one per word.
; Underrun: with no reply queued the device answers 0xFF. A filler prefetched at the end of a
; frame is replaced at the next CS fall if the host has queued data by then (pull ifempty).
; Edges are seen 3-4 clocks after they happen, so SCK must stay below about f_clk / 24.
.program spi_target_mode0
    ldi x, 255
    mov x, ::x              ; X = 0xff00: the filler byte, left-justified like a pulled byte
start:
    set event, 1            ; re-arm the CS event (events are one-shot)
    mov y, %osr             ; bits of the current reply byte already clocked out
    jmp !y fresh            ; none: a prefetched reply byte that was never clocked is kept
    out null, 16            ; some: drop the rest of a byte cut off by CS (cannot resume mid-byte)
fresh:
    wait 0 inpin 2          ; frame starts when CS goes low
    pull ifempty noblock    ; replace a stale filler / dropped byte with queued data
    jmp first
byte:
    pull noblock            ; prefetch the next reply (MISO must be valid before the first edge)
first:
    ldi y, 7
bit:
    mov pins, ::osr         ; present the current reply bit (OSR MSB) without consuming it
    wait 1 edge 1           ; SCK rises: the controller samples MISO, we sample MOSI
    in pins, 1
    out null, 1             ; the bit has been clocked: consume it
    wait 0 edge 1           ; SCK falls
    jmp y-- bit
    push noblock            ; deliver the byte (dropped if the host let the RX FIFO fill)
    jmp byte                ; the frame end is handled by the CS event vector
