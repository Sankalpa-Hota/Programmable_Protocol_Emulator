; DALI forward frame: start bit 1, address byte, data byte, MSB first, Manchester at 1200 bit/s (1 = rising edge
; in mid-bit), bus idle high. One tick = one bit. OUT_BASE = SET_BASE = bus, TX_MODE = 3. Host word: address << 8 | data.
.program dali_tx
    set pins, 1
    set y, 1
.wrap_target
    pull block
    mov x, osr
    shr x, x
    in y, 1                 ; start bit and the first 15 bits
    in x, 15
    mov x, osr
    mov osr, isr
    mov isr, null
    out pins, 16
    mov osr, x              ; the coder is busy for 16 ticks
    out null, 15
    out pins, 1
    set pins, 1     [5]     ; after the last bit: with the words above, more than 22 half bits of idle bus
.wrap
