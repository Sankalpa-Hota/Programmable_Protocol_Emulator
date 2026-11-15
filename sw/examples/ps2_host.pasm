; PS/2 host, both directions: receives device frames and sends host commands (reset, set LEDs).
; Pins: DATA = IN_BASE = SET_BASE = OUT_BASE, CLK = DATA + 1 = JMP_PIN, SET_COUNT 2. Both lines are open
;   drain with pull-ups: the program only switches the direction (output low or released).
; Configuration: IN_RIGHT=1, OUT_RIGHT=1, CLKDIV + 1 = 50 at 50 MHz, so one tick is 1 us.
; Receive: each device frame is pushed as an 11-bit word (bit 0 start, bits 1-8 data, bit 9 parity,
;   bit 10 stop), as in ps2_rx.
; Send: the host pushes byte | odd parity << 8. The program holds CLK low for about 124 us, pulls DATA low
;   (start bit), releases CLK and puts one bit out per device clock while CLK is low. After the stop bit it
;   pushes the device ACK (1 word, bit 0 = 0 when the device acknowledged).
.program ps2_host
    set pins, 0             ; the lines are only ever pulled low
    set pindirs, 0          ; both released
.wrap_target
idle:
    pull noblock            ; empty TX FIFO: the OSR stays marked empty
    jmp !osre send
    jmp pin idle            ; CLK high: no device frame
    in pins, 1              ; CLK low: the start bit is on DATA
    set x, 9
rbit:
    wait 1 inpin 1
    wait 0 inpin 1          ; falling clock edge: data is valid
    in pins, 1
    jmp x-- rbit
    push block
    wait 1 inpin 1
    jmp idle
send:
    mov osr, ~osr           ; a 0 bit pulls DATA low: drive the inverted bits as directions
    set pindirs, 2          ; inhibit: CLK low
    ldi y, 30
inh:
    jmp y-- inh     [3]     ; 124 us
    set pindirs, 3          ; DATA low (start bit)
    set pindirs, 1  [3]     ; release CLK: the device starts clocking
    set x, 8                ; 8 data bits and the parity bit
sbit:
    wait 0 inpin 1          ; the device holds CLK low: change data
    out pindirs, 1
    wait 1 inpin 1          ; the device samples on the rising edge
    jmp x-- sbit
    wait 0 inpin 1
    set pindirs, 0          ; release DATA: stop bit
    wait 1 inpin 1
    wait 0 inpin 1          ; 11th clock: the device pulls DATA low as ACK
    in pins, 1
    push block
    wait 1 inpin 1
    wait 1 inpin 0          ; the device released DATA
.wrap
