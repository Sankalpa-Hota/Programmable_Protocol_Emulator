; MIL-STD-1553B remote terminal, address 5, 1 Mbit/s: decodes command words, takes data words (receive command) or sends
; its own (transmit command), and answers with its status word. 10 ticks per bit.
; Received line: IN_BASE = JMP_PIN = positive, IN_BASE + 1 = negative; sent line: SET_BASE = positive, + 1 = negative.
; CRC_ON_IN, CRC_ON_OUT, POLY 1 (parity), MSB first. Host, once: 4 data words for transmit commands.
; To the host: the command word (shifted left by 5), then the data words of a receive command.
.program mil1553_rt
    mem seek 0 own
    set x, 3
load:
    pull block
    mov isr, osr
    mem write own
    jmp x-- load
.wrap_target
top:
    set x, 15               ; 3 us without a high level: between two messages
idle:
    jmp pin, top
    jmp x-- idle
    wait 1 inpin 0          ; command word: first half of the sync is high
    wait 1 inpin 1  [7]
    call word
    mov y, crc              ; 17 bits with an odd number of ones
    jmp !y top
    mov osr, x
    out y, 5
    ldi x, 5
    jmp x!=y top
    mov isr, osr
    push noblock            ; the command without the terminal address
    out x, 1
    out null, 5
    out y, 5
    jmp !x receive
    mov x, y
    jmp report
receive:
    sub y, 1                ; number of words - 1, 0 means 32
    ldi x, 31
    and y, x
rword:
    mov osr, y
    wait 1 inpin 0  [7]     ; middle of the sync
    call word
    mov isr, x
    push noblock
    mov y, osr
    jmp y-- rword
    set x, 0
    jmp report
word:                       ; 16 bits and parity; X = the word
    mov isr, null
    mov crc, null
    set y, 15       [4]
bit:
    in pins, 1
    jmp pin, one
    wait 1 inpin 0
    jmp next
one:
    wait 0 inpin 0
next:
    nop             [3]
    jmp y-- bit
    mov x, isr
    in pins, 1      [2]
    ret
report:                     ; X = number of words after the status word
    mov isr, x
    set x, 14               ; about 6 us after the command
r1:
    jmp x-- r1      [2]
    mov crc, null
    mem seek 0 own
    set x, 20               ; status word: address 5, no flags
    mov osr, ::x
    set y, 15
    set pins, 1     [7]     ; command and status sync
    nop             [6]
    set pins, 2     [7]
    nop             [3]
    jmp tbit                ; the loop starts a new page of 64 words
tbit:
    out x, 1
    jmp !x tzero
    set pins, 1     [4]
    set pins, 2     [1]
    jmp y-- tbit
    mov x, crc              ; odd parity
    jmp !x podd
    set pins, 2     [4]
    set pins, 1     [1]
    jmp tnext
tzero:
    set pins, 2     [4]
    set pins, 1     [1]
    jmp y-- tbit
    mov x, crc
    jmp !x podd
    set pins, 2     [4]
    set pins, 1     [1]
    jmp tnext
podd:
    set pins, 1     [4]
    set pins, 2     [1]
    jmp tnext
tnext:
    mov x, isr
    jmp !x tend
    set pins, 2             ; data sync
    sub x, 1
    mov isr, x
    mem read own
    mov crc, null
    set y, 15       [7]
    nop             [1]
    set pins, 1     [7]
    nop             [3]
    jmp tbit
tend:
    set pins, 0
.wrap
