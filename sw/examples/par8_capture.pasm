; 8-bit parallel capture with a pixel clock and a line-valid signal, as from a camera sensor.
; Pins: D0..D7 = IN_BASE..IN_BASE+7 (inputs), PCLK = pin 12, HSYNC (line valid, high during pixels) = pin 13 = JMP_PIN.
; A pixel is taken on every rising PCLK edge while HSYNC is high; the sensor changes the data on the falling edge.
; Configuration: IN_RIGHT=0, AUTOPUSH=1, PUSH_THRESH=16: two pixels per RX word, the first one in the high byte.
; Each line must hold an even number of pixels. CLKDIV=0: the loop needs 5 ticks per pixel, so PCLK up to f/10.
; The 4-word RX FIFO holds 8 pixels; the host drains it while HSYNC is low between lines.
.program par8_capture
.define PCLK 12
    mov pindirs, null           ; D0..D7 are inputs
.wrap_target
pix:
    wait 0 pin PCLK
    wait 1 pin PCLK             ; rising edge
    jmp pin take                ; HSYNC high at this edge: a pixel
    jmp pix                     ; between lines
take:
    in pins, 8                  ; autopush every second pixel
.wrap
