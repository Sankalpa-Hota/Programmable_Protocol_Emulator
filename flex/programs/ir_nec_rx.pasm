; NEC infrared receiver behind a demodulator (idle high, mark = low). One tick = 20 us.
; IN_BASE = JMP_PIN, IN_RIGHT, AUTOPUSH (16). Host gets two words per key: address and command with complements.
; A repeat code raises IRQ flag 0.
.program ir_nec_rx
.wrap_target
idle:
    wait 1 inpin 0
    wait 0 inpin 0          ; a mark starts
    set x, 24
mark:
    jmp x-- mark    [7]     ; 4 ms later a leader is still low; anything else is not
    jmp pin idle
    wait 1 inpin 0
    set x, 14
space:
    jmp x-- space   [7]     ; 2.44 ms into the space: data is still high (4.5 ms), a repeat has its last mark (2.25 to 2.81 ms)
    jmp pin data
    irq set 0
    jmp idle
data:
    wait 0 inpin 0
    set y, 31
bit:
    wait 1 inpin 0
    set x, 4
half:
    jmp x-- half    [7]     ; 0.82 ms after the mark: high = 1
    in pins, 1
    wait 0 inpin 0
    jmp y-- bit
.wrap
