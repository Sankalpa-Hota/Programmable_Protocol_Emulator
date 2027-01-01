; LIN responder, 8 ticks per bit: finds the break, checks the sync byte and the protected identifier, answers identifier
; 0x23 with 4 bytes and the enhanced checksum, and takes the 3 bytes (2 data, checksum) of identifier 0x10 for the host.
; Wire = IN_BASE = JMP_PIN = SET_BASE = OUT_BASE (open drain, value 0, REL_START), OUT_RIGHT, IN_RIGHT.
; Host: 4 new data bytes at any time; they are taken over together, between two frames.
.program lin_responder
.wrap_target
top:
    jmp txempty, break
    mem seek 0 own
    set x, 3
load:
    pull block
    mov isr, osr
    mem write own
    jmp x-- load
break:
    wait 1 inpin 0
    wait 0 inpin 0
    set x, 43               ; 11 bit times
b1:
    jmp pin, break
    jmp x-- b1
    wait 1 inpin 0
    call receive
    ldi y, 0x55
    jmp x!=y top
    call receive
    ldi y, 0xA3             ; 0x23 with its parity bits
    jmp x!=y other
    mem seek 0 own
    nop             [7]     ; response space
    call send
    call send
    call send
    call send
    mov osr, y              ; sum with the carries added back in
    out x, 8
    out y, 8
    add y, x
    mov osr, y
    out x, 8
    out y, 8
    add y, x
    mov osr, ~y
    call check
    jmp top
other:
    ldi y, 0x50             ; 0x10 with its parity bits
    jmp x!=y top
    call receive
    push noblock
    call receive
    push noblock
    call receive
    push noblock
.wrap
receive:                    ; X = byte, also ready in the ISR for a push
    wait 1 inpin 0
    wait 0 inpin 0  [3]
    mov isr, null
    set y, 7
r1:
    nop             [5]
    in pins, 1
    jmp y-- r1
    mov osr, isr
    out null, 8
    out x, 8
    ret
send:                       ; next byte from memory, added to Y
    mem read own
    mov x, osr
    add y, x
check:
    mov osr, ~osr
    set pindirs, 1  [6]
    set x, 7
t1:
    out pindirs, 1  [6]
    jmp x-- t1
    set pindirs, 0  [7]
    ret
.data
    .word 0x11
    .word 0x22
    .word 0x33
    .word 0x44
