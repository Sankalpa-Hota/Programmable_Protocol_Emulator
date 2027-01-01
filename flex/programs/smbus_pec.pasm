; SMBus controller with packet error check (CRC-8) and clock stretching. The CRC unit reads every byte back from the
; wire, sent or received. Host word: address of a routine << 8 | byte. Routines: start, send, restart, read, write_pec
; (sends the CRC, then stop), read_pec (reads and checks the CRC, then stop: 0 to the host = good).
; SDA = OUT_BASE = SET_BASE = IN_BASE = JMP_PIN, SCL = SDA + 1 = SIDE_BASE (SIDE_DIR: 1 = low), pin values 0, 4 ticks
; per clock, CRC_ON_IN, POLY 0xE0. If the device does not answer the host gets 0xFFFF and the bus a stop.
.program smbus_pec
.side_set 1
idle:
    pull block      side 0
    out pc, 8       side 0
next:
    pull block      side 1
    out pc, 8       side 1
restart:
    set pindirs, 0  side 1 [1]
    wait 1 inpin 1  side 0 [1]
    set pindirs, 1  side 0 [1]
    jmp send        side 1
start:
    mov crc, null   side 0
    set pindirs, 1  side 0 [1]
send:
    call bits       side 1
    set pindirs, 0  side 1 [1]
    wait 1 inpin 1  side 0 [1]
    jmp pin, silent side 0
    mov isr, null   side 1
    jmp next        side 1
read:
    mov osr, ~null  side 1
    call bits       side 1
    set pindirs, 1  side 1 [1]
    wait 1 inpin 1  side 0 [1]
    push block      side 0
    jmp next        side 1
write_pec:
    mov osr, ::crc  side 1
    call bits       side 1
    set pindirs, 0  side 1 [1]
    wait 1 inpin 1  side 0 [1]
    jmp pin, silent side 0
    mov isr, null   side 1
    jmp stop        side 1
read_pec:
    mov osr, ~null  side 1
    call bits       side 1
    set pindirs, 0  side 1 [1]
    wait 1 inpin 1  side 0 [1]
    mov isr, crc    side 0
    jmp report      side 1
silent:
    mov isr, ~null  side 0
report:
    push block      side 1
stop:
    set pindirs, 1  side 1 [1]
    wait 1 inpin 1  side 0 [1]
    set pindirs, 0  side 0 [3]
    jmp idle        side 0
bits:
    set y, 7        side 1
bit:
    out x, 1        side 1
    mov pindirs, ~x side 1
    wait 1 inpin 1  side 0 [1]
    in pins, 1      side 0
    jmp y-- bit     side 1
    ret             side 1
