; Peripheral on an 8080-style processor bus (CS, RD, WR low active, A0): address 0 is data, address 1 reads the status
; (bit 0: a byte is waiting, bit 1: there is room). CLKDIV 0. OUT_BASE = D0 (OUT_COUNT 8), IN_BASE = CS, then RD, WR, A0
; and one free pin, so that D0 is pin IN_BASE + 5. The four control pins are the address of the next instruction.
; Host: bytes for the processor; from the processor: A0 << 8 | byte.
.program i8080_device
    jmp loop                        ; CS RD WR A0 = bits 0 to 3
    jmp loop
    jmp put_data                    ; CS 0, RD 1, WR 0
    jmp loop
    jmp get_data                    ; CS 0, RD 0, WR 1
    jmp loop
    jmp loop
    jmp loop
    jmp loop
    jmp loop
    jmp put_command
    jmp loop
    jmp get_status
    jmp loop
    jmp loop
    jmp loop
loop:
    mov pindirs, null
.wrap_target
    mov x, pins
    and x, 15
    mov pc, x
get_data:
    pull noblock
    mov pins, osr
hold:
    mov pindirs, ~null
    wait 1 inpin 1
    jmp loop
get_status:
    set y, 0
    jmp txempty, s1
    add y, 1
s1:
    jmp rxfull, s2
    add y, 2
s2:
    mov pins, y
    jmp hold
put_command:
    set y, 1
    jmp put
put_data:
    set y, 0
put:
    wait 1 inpin 2
    mov osr, pins
    out null, 3
    out x, 8
    in y, 8
    in x, 8
    push block
.wrap
