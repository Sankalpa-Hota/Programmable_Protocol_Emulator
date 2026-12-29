; Modbus RTU server on RS-485, unit address 17, 8 registers in the engine's own memory, 8 ticks per bit. Frames are
; found by the 3.5 characters of silence; the CRC unit checks the request and makes the CRC of the answer.
; Functions 3 (read registers) and 6 (write one register); any other function gets exception 1.
; SET_BASE = OUT_BASE = TX, driver enable = TX + 1 (SET_COUNT 2), IN_BASE = JMP_PIN = RX. OUT_RIGHT, IN_RIGHT,
; CRC_ON_IN, POLY 0xA001. Own memory: words 0 to 15 = registers, one byte per word, high byte first; 16 to 23 = request.
.program modbus_server
.wrap_target
top:
    set pins, 1             ; driver off
    mov crc, ~null
    mem seek 16 own
quiet:
    ldi x, 139              ; 35 bit times
q1:
    jmp !pin, quiet
    jmp x-- q1
    set x, 7
request:
    wait 1 inpin 0
    wait 0 inpin 0  [7]
    mov isr, null
    set y, 7        [2]
r1:
    in pins, 1      [6]
    jmp y-- r1
    mem write own           ; the byte is in the upper half
    jmp x-- request
    mov x, crc
    jmp !x good
    jmp top
good:
    mem seek 16 own
    call byte
    ldi y, 17
    jmp x!=y top
    ldi x, 139              ; silence before the answer
g1:
    jmp x-- g1      [1]
    set pins, 3
    call byte               ; function
    mov crc, ~null
    ldi y, 6
    jmp x!=y not6
    mov isr, null
    mem seek 20 own         ; write one register
    call byte
    in x, 8
    call byte
    in x, 8                 ; ISR = low byte, high byte
    call find
    mov osr, isr
    mem write own           ; the lower half of a word counts
    out null, 8
    mov isr, osr
    mem write own
    mem seek 16 own
    set x, 7
    jmp echo                ; the answer is the request
not6:
    ldi y, 3
    jmp x!=y other
    jmp read_regs
other:
    jmp exception
send:
    mov isr, osr
    out crc, 8
    mov osr, isr
    set pins, 2     [6]
    set y, 7
t1:
    out pins, 1     [6]
    jmp y-- t1
    set pins, 3     [7]
    ret
byte:                       ; X = next byte of the request
    mem read own
    out null, 8
    out x, 8
    ret
find:                       ; memory pointer = register of the request
    mem seek 19 own
    mem read own
    out null, 8
    out x, 8
    and x, 7
    add x, x
    ldi y, 192
    or x, y
    mem seek x own
    ret
echo:
    mem read own
    out null, 8
    call send
    jmp x-- echo
    jmp top
exception:
    ldi x, 17
    mov osr, x
    call send
    mem seek 17 own
    call byte
    ldi y, 128
    or x, y
    mov osr, x
    call send
    set x, 1
    mov osr, x
    call send
    jmp send_crc
read_regs:
    ldi x, 17
    mov osr, x
    call send
    set x, 3
    mov osr, x
    call send
    mem seek 21 own
    call byte               ; number of registers
    add x, x
    mov osr, x
    call send
    mov isr, x
    call find
    mov x, isr
    sub x, 1
data:
    mem read own
    call send
    jmp x-- data
send_crc:
    mov osr, crc
    call send
    mov osr, isr
    out null, 8
    call send
    jmp top
.data
    .word 0x10
    .word 0x11
    .word 0x12
    .word 0x13
    .word 0x14
    .word 0x15
    .word 0x16
    .word 0x17
    .word 0x18
    .word 0x19
    .word 0x1A
    .word 0x1B
    .word 0x1C
    .word 0x1D
    .word 0x1E
    .word 0x1F
