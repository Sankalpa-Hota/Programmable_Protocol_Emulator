; SSI absolute encoder: a burst of clocks reads the position, MSB first; Gray code becomes binary here.
; 8 ticks per bit. SIDE_BASE = CLOCK, JMP_PIN = DATA. Host, per reading: number of bits - 1 (up to 15).
.program ssi_rx
.side_set 1
.wrap_target
    pull block      side 1
    mov y, osr      side 1
    set x, 0        side 1
    nop             side 0 [3]      ; the encoder holds its position
bit:
    nop             side 1 [3]
    jmp pin, one    side 0
    jmp store       side 0
one:
    xor x, 1        side 0          ; binary bit = XOR of the Gray bits so far
store:
    in x, 1         side 0
    jmp y-- bit     side 0
    push block      side 1
    set y, 50       side 1          ; 25 us pause: the encoder follows its shaft again
pause:
    jmp y-- pause   side 1 [3]
.wrap
