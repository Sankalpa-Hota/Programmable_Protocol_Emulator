; RC6 mode 0 infrared receiver, after a demodulator (low = carrier). One tick = 1/16 of T = 27.8 us, T = 444 us.
; Leader 6T + 2T, start bit, 3 mode bits, a toggle bit of double width, 16 bits; 1 = carrier then pause.
; IN_BASE = JMP_PIN = input, MSB first. To the host: mode << 1 | toggle, then address << 8 | command.
.program ir_rc6_rx
.wrap_target
top:
    mov osr, ~null
    wait 1 inpin 0
    wait 0 inpin 0
    set x, 39
leader:
    jmp pin, top            ; carrier for at least 5T
    jmp x-- leader
    wait 1 inpin 0
    wait 0 inpin 0          ; start bit
    wait 1 inpin 0
    set y, 2
mode:
    set x, 17               ; look at the middle of the first half bit
    call get
    jmp y-- mode
    set x, 27               ; toggle bit: 2T + 2T
    call get
    push noblock
    set x, 35
    call get
    set y, 14
data:
    set x, 17
    call get
    jmp y-- data
    push noblock
.wrap
get:
    jmp x-- get
    jmp pin, high
    in osr, 1
    wait 1 inpin 0          ; the edge in mid-bit is the next time reference
    ret
high:
    in null, 1
    wait 0 inpin 0
    ret
