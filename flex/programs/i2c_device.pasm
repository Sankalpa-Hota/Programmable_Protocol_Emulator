.program i2c_device
; I2C device with 16 registers of 8 bits in the engine's own memory (words 192-207). The host is not
; needed during a transfer. Write: register number, then data. Read: data from the last register number on.
; SDA = in_base = out_base = set_base (open drain, value 0), SCL = jmp_pin = pin 1.
; The event is a falling SDA. It is armed only while SCL is high, so it means START.
.define SCL 1
.define ADDR 0x50
idle:
    set event, 1
hang:
    jmp hang
start:                          ; START, also a repeated one
    set pindirs, 0
    wait 0 pin SCL
    call byte                   ; address and direction
    mov x, isr
    shr y, x                    ; Y = address, flag = 1 for a read
    ldi x, ADDR
    jmp x!=y idle
    call ack                    ; the flag is kept
    jmp c, read
    call byte                   ; register number
    mov x, isr
    and x, 15
    ldi y, 192
    or x, y
    mem seek x own
    call ack
store:
    call byte
    mem write own
    call ack
    jmp store

read:
    mem read own
    mov osr, ~osr               ; pull low for a 0
    out null, 8
    ldi x, 7
rbit:
    out pindirs, 1
    wait 1 pin SCL
    wait 0 pin SCL
    jmp x-- rbit
    set pindirs, 0
    mov isr, null
    wait 1 pin SCL              ; the controller's answer: 0 = send more
    in pins, 1
    mov x, isr
    wait 0 pin SCL
    jmp !x read
    jmp idle

byte:                           ; 8 bits to ISR, starting with SCL low
    mov isr, null
    ldi x, 7
bbit:
    wait 1 pin SCL
    in pins, 1
    set event, 1
    wait 0 pin SCL
    set event, 0
    jmp x-- bbit
    ret

ack:                            ; hold SDA low for one clock pulse
    set pindirs, 1
    wait 1 pin SCL
    wait 0 pin SCL
    set pindirs, 0
    ret
