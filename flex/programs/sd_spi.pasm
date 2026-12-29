; SD card in SPI mode: a command, its answer R1, and a data block with CRC16 check. 4 ticks per clock.
; SIDE_BASE = SCK, OUT_BASE = MOSI (OUT_COUNT 1), SET_BASE = CS, IN_BASE = JMP_PIN = MISO, MSB first, AUTOPULL,
; AUTOPUSH (16), CRC_ON_IN, POLY 0x8408. Host: words to read (0 or 256), then the 6 bytes of the command.
; To the host: R1, then the data words, the card's CRC and the CRC unit (0 = the block is good).
.program sd_spi
.side_set 1
    set pins, 1     side 0
    mov pins, ~null side 0
    ldi y, 79       side 0          ; at least 74 clocks before the first command
.wrap_target
gap:
    nop             side 0 [1]
    jmp y-- gap     side 1 [1]
    out x, 16       side 0
    set y, 47       side 0
    set pins, 0     side 0
command:
    out pins, 1     side 0 [1]
    jmp y-- command side 1 [1]
    mov pins, ~null side 0
answer:
    nop             side 0 [1]
    jmp pin, answer side 1 [1]
    set y, 6        side 0
r1:
    nop             side 0 [1]
    in pins, 1      side 1
    jmp y-- r1      side 1
    push block      side 0
    jmp !x end      side 0
token:
    nop             side 0 [1]
    jmp pin, token  side 1 [1]      ; 0xFE: the 0 is the last bit
    mov crc, null   side 0
word:
    set y, 15       side 0
bit:
    nop             side 0
    in pins, 1      side 1 [1]
    jmp y-- bit     side 0
    jmp x-- word    side 0          ; one word more: the CRC
    mov isr, crc    side 0
    push block      side 0
end:
    set pins, 1     side 0
    set y, 7        side 0
.wrap
