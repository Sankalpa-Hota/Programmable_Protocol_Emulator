; Low-speed USB packet sender (1.5 Mbit/s), with the CRC16 computed on the chip.
; Pins: D+ = OUT_BASE = SET_BASE, D- = OUT_BASE + 1 (the line coder drives D- as the complement).
; Configuration: OUT_RIGHT=1 (USB is LSB first), AUTOPULL=1, PULL_THRESH=0 (16), SET_COUNT=2,
;   TX_MODE=2 (NRZI), TX_DIFF=1, STUFF_N=6, STUFF_ANY=0 (USB rule: a 0 after six 1s),
;   CRC_ON_OUT=1, POLY=0xA001 (CRC16, reflected), one bit per tick: CLKDIV + 1 + CLKFRAC/16 = f_clk / 1.5 MHz.
; Low speed: idle J is D+ = 0, D- = 1; a line level of 0 from the coder is J.
; Host, for each packet: push (number of data bytes - 1), then (PID << 8) | 0x80 (the SYNC byte
; 0x80 goes first), then the data bytes, two per word, low byte first. At least one data byte.
.program usb_ls_tx
    set pins, 2             ; idle J (D+ = 0, D- = 1)
.wrap_target
    pull block              ; number of data bytes - 1
    mov x, osr
    out null, 16            ; empty the OSR so the next OUT refills from the FIFO
    out pins, 16            ; SYNC and PID: NRZI-coded and bit-stuffed by the line coder
    mov crc, ~null          ; the CRC16 covers the data bytes only: start it here (all ones)
byte:
    out pins, 8             ; one data byte, also fed to the CRC (CRC_ON_OUT)
    jmp x-- byte
    mov osr, ~crc           ; USB sends the inverted CRC16, LSB first
    out pins, 16
    set pins, 0     [1]     ; end of packet: SE0 (D+ = D- = 0) for two bit times; waits for the coder to drain
    set pins, 2             ; then J; the line stays J while the next pull waits
.wrap
