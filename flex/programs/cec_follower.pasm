; HDMI-CEC follower with logical address 4: finds the start bit, reads the blocks and acknowledges those sent to it by
; holding the wire low in the acknowledge bit. One tick = 25 us. IN_BASE = JMP_PIN = SET_BASE = wire (open drain, value 0,
; REL_START), MSB first. To the host: byte << 1 | end of message.
.program cec_follower
.wrap_target
start:
    wait 1 inpin 0
    wait 0 inpin 0
    set x, 61               ; low for more than 3.1 ms: start bit
s1:
    jmp pin, start
    jmp x-- s1
    wait 1 inpin 0
    wait 0 inpin 0
    call block
    mov x, isr
    shr x, x
    and x, 15
    set y, 4
    jmp x!=y start
ack:
    set pindirs, 1
    set x, 52               ; low for 1.5 ms with the instructions before (1.3 to 1.7 allowed)
a1:
    jmp x-- a1
    set pindirs, 0
    mov x, isr
    push noblock
    tst x, 1
    jmp c, start
    wait 1 inpin 0
    wait 0 inpin 0
    call block
    jmp ack
.wrap
block:                      ; 8 bits and end of message, up to the falling edge of the acknowledge bit
    mov isr, null
    set y, 8
bit:
    set x, 38               ; 1.05 ms after the falling edge
b1:
    jmp x-- b1
    in pins, 1
    wait 1 inpin 0
    wait 0 inpin 0
    jmp y-- bit
    ret
