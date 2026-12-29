; BiSS-C encoder, controller side: clocks until the encoder has acknowledged and sent its start bit, reads 16 bits
; (14 position, error, warning) and the CRC6. 4 ticks per clock. SIDE_BASE = MA, IN_BASE = JMP_PIN = SLO, MSB first,
; AUTOPUSH (16), CRC_ON_IN, POLY 0x30. Host: any word starts a reading. To the host: the 16 bits, then the CRC unit,
; which holds one fixed value if the frame was good.
.program biss_c
.side_set 1
.wrap_target
    pull block      side 1
    mov crc, null   side 1
ack:
    nop             side 0 [1]
    jmp pin, ack    side 1 [1]
start:
    nop             side 0 [1]
    jmp !pin, start side 1 [1]
    nop             side 0 [1]      ; the control bit
    nop             side 1
    set x, 21       side 1
bit:
    nop             side 0 [1]
    in pins, 1      side 1
    jmp x-- bit     side 1
    mov isr, crc    side 1
    push block      side 1
    set x, 31       side 1          ; the encoder's time-out
pause:
    jmp x-- pause   side 1 [3]
.wrap
