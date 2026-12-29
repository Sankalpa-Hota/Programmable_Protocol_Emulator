; IrDA SIR receiver: 16 ticks per bit, IN_BASE = JMP_PIN = light detector (1 = pulse), IN_RIGHT. A pulse is 3 ticks
; wide; every bit is looked at twice, 2 ticks apart, so a sender 0.87 % off is still read at the last bit.
; To the host: one byte per word.
.program irda_rx
    set x, 1
.wrap_target
    set y, 7
    wait 0 inpin 0
    wait 1 inpin 0  [7]     ; start pulse
    nop             [7]
bit:
    jmp pin, low     [1]
    jmp pin, low2
    in x, 1         [7]     ; no pulse: 1
    nop             [3]
    jmp y-- bit
    jmp done
low:
    nop
low2:
    in null, 1      [7]     ; pulse: 0
    nop             [3]
    jmp y-- bit
done:
    in null, 8
    push noblock
.wrap
