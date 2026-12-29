; SBUS (radio control) receiver: 100 kbit/s, 8E2, inverted line, 25-byte frames. Finds the pause between frames, checks
; the header 0x0F and gives the host the 16 channels as whole 11-bit words, then the flags byte.
; 16 ticks per bit, IN_BASE = JMP_PIN = input, IN_RIGHT, AUTOPUSH with PUSH_THRESH 11.
.program sbus_rx
.wrap_target
top:
    set x, 63
pause:
    jmp pin, top    [7]     ; 64 bit times without a start bit
    jmp x-- pause   [7]
    mov osr, ~null
    call byte
    mov x, ::isr
    mov isr, null
    ldi y, 240              ; 0x0F, reversed
    jmp x!=y top
    set x, 22               ; 22 bytes of channels and the flags
next:
    call byte
    jmp x-- next
    push noblock
.wrap
byte:
    wait 1 inpin 0  [7]
    nop             [7]
    set y, 7        [5]
bit:
    jmp pin, zero
    in osr, 1       [7]
    jmp more
zero:
    in null, 1      [7]
    nop
more:
    nop             [4]
    jmp y-- bit
    nop             [7]     ; over the parity bit into the stop bits
    nop             [7]
    nop             [7]
    ret
