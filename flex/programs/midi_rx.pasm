; MIDI receiver, 31250 bit/s, with running status: every data byte goes to the host together with the status byte it
; belongs to, status << 8 | data. Real-time bytes (0xF8 and up) can come anywhere and are left out.
; 16 ticks per bit, IN_BASE = input, IN_RIGHT.
.program midi_rx
.wrap_target
top:
    wait 1 inpin 0
    wait 0 inpin 0  [7]
    nop             [7]
    set x, 7        [6]
bit:
    in pins, 1      [7]
    nop             [6]
    jmp x-- bit
    in null, 8
    mov y, isr
    mov isr, null
    ldi x, 128
    tst y, x
    jmp c, status
    in y, 8
    in osr, 8
    push noblock
    jmp top
status:
    ldi x, 248
    cmp y, x
    jmp !c, top
    mov osr, y
.wrap
