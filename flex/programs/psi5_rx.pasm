; PSI5 sensor receiver, 125 kbit/s Manchester, 10 data bits and 3 CRC bits after two start bits.
; Line coder: TX_MODE = 3, RX_CODE, RX_SYNC, one bit per tick; event on the first rising edge (EV_PC = sof). IN_RIGHT.
; PSI5 sends a 0 as a rising edge, the coder calls that a 1: the program inverts the word.
; Host: start bits in bits 1..0, data in 11..2, CRC in 14..12 (first bit lowest).
.program psi5_rx
idle:
    jmp idle
sof:
    in pins, 15
    in null, 1              ; right-justify
    mov isr, ~isr
    push block
    set event, 1
    jmp idle
