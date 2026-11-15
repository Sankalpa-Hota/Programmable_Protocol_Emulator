; CAN arbitration watcher: samples the node's own TX and the bus (RX) at about 75 percent of every bit from the
; start of frame, and pulls the LOST pin low for two ticks the first time TX is recessive while RX is dominant.
; Pins: IN_BASE = TX, IN_BASE + 1 = RX (pin 5 in the test), SET_BASE = LOST (SET_COUNT 1).
; Configuration: IN_RIGHT=0 (TX in bit 0, RX in bit 1), CLKDIV + 1 = clocks per bit / 10 (CLKDIV = 4 at 1 Mbit/s
;   and 50 MHz): one bit is 10 ticks and the compare loop below is exactly 10 ticks long.
; Host, per frame: push 0xFFFF (16 bit times are watched: SOF, identifier, RTR and up to 3 stuff bits).
; IRQ flag 2 is set when arbitration was lost.
.program can_arb_watch
.define RX 5
    set pins, 1             ; LOST idle high
.wrap_target
top:
    pull block              ; one word per frame: one bit per bit time to watch
    ldi y, 1                ; TX = 1, RX = 0: this node lost
    wait 1 pin RX           ; bus idle
    wait 0 pin RX     [5]   ; start of frame, then to about 75 percent of the bit
bit:
    mov isr, null
    in pins, 2              ; sample TX and RX together
    mov x, isr
    jmp x!=y ok
    set pins, 0       [1]   ; lost: pulse LOST low
    set pins, 1
    irq set 2
    jmp top
ok:
    out null, 1       [4]
    jmp !osre bit           ; 10 ticks per bit
.wrap
