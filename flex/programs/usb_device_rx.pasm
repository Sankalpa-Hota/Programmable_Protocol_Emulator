; Low-speed USB device, receiving half: checks every packet and tells the answering half (usb_device_tx)
; when to start. D+ = IN_BASE = EV_PIN, D- = IN_BASE + 1. Configuration: TX_MODE=2 (NRZI), STUFF_N=6,
; RX_SYNC=1, RX_CODE=1, CRC_ON_IN=1, POLY=0xA001, one bit per tick, event on D+ rising (EV_PC=sop).
; Shared flags: 0 answer now; 1 the answer is an ACK (else data or NAK); 2 the host acknowledged our data.
; To the host of the chip: 0x8000 + data PID with its nibbles swapped (0x3C DATA0, 0xB4 DATA1), then one
;   word per byte, then the first CRC byte, then 0x80D2 (SETUP) or 0x801E (OUT) if the packet was good and
;   is being acknowledged. A packet without that last word was damaged or did not fit: drop it.
; From the host of the chip: a new token word (see .data); it replaces the old one at the next IN token,
;   which is what SET_ADDRESS needs.
.program usb_device_rx
; the low nibble of the PID jumps to one of these 16 words
    jmp ignore
    jmp t_out
    jmp ack
    jmp data0
    jmp ignore
    jmp ignore
    jmp ignore
    jmp ignore
    jmp ignore
    jmp t_in
    jmp ignore
    jmp data1
    jmp ignore
    jmp t_setup
    jmp ignore
    jmp ignore
ignore:                     ; wait for the end of this packet (SE0), then listen again
    set x, 3
ig1:
    tst x, pins             ; D+ or D- high: not SE0
    jmp c, ig1
rearm:
    set event, 1
idle:
    jmp idle
sop:                        ; the first K of a packet
    in pins, 8              ; SYNC
    in pins, 4              ; low nibble of the PID
    mov pc, isr
ack:
    in pins, 4
    mov pc, isr             ; low nibble 2: goes to 0x20 + high nibble
t_in:
    irq clear 1
    set y, 6
    cmp y, 0                ; flag = 0: IN
    jmp token
t_out:
    set y, 14
    jmp t_o
; words 0x20 to 0x2F: only 0x2D is a correct ACK. A new packet may start two bits after this one.
    jmp ignore
    jmp ignore
    jmp ignore
    jmp ignore
    jmp ignore
    jmp ignore
    jmp ignore
    jmp ignore
    jmp ignore
    jmp ignore
    jmp ignore
    jmp ignore
    jmp ignore
    irq set 2
    set event, 1
    jmp ignore
t_setup:
    set y, 2
t_o:
    irq set 1
    tst y, 2                ; flag = 1: SETUP or OUT
token:
    in pins, 4              ; high nibble of the PID
    mov x, isr
    and x, 15
    jmp x!=y ignore
    mem seek 0 own
    mem read own
    mov x, osr              ; the token this device answers to
    mem write own           ; keep the PID for the report
    mem read own            ; OSR = CRC16 residue, for the data packet
    jmp tok16
    nop
    nop
    nop
tok16:
    jmp c, t16_out
    in pins, 16             ; address, endpoint and CRC5
    mov y, isr
    jmp x!=y other
    irq set 0               ; IN for us: answer
    jmp txempty, pass
    pull                    ; a new token word
    mov isr, osr
    mem seek 0 own
    mem write own
pass:
    jmp ignore
t16_out:
    in pins, 16
    mov y, isr              ; X = Y now means: the next data packet is for us
other:
    set event, 1
    jmp idle
data0:
    jmp x!=y pass
    in pins, 4
    mov x, isr
    xor x, 12
    and x, 15
    jmp !x payload
    jmp ignore
data1:
    jmp x!=y pass
    in pins, 4
    mov x, isr
    xor x, 4
    and x, 15
    jmp !x payload
    jmp ignore
payload:
    jmp rxfull, pass
    push
    mov crc, ~null
    set x, 3
    mov y, osr
byte:
    in pins, 8
    tst x, pins             ; both low one bit after a byte: end of packet
    jmp c, more
    mov x, crc
    jmp x!=y other          ; damaged: stay silent, the host sends it again
    irq set 0               ; good: acknowledge
    mem seek 1 own
    mem read own
    mov isr, osr
    push
    jmp ignore              ; skip our own ACK
more:
    jmp rxfull, pass
    push
    jmp byte
.data
    .word 0xD005            ; address (7 bits), endpoint (4), CRC5 (5): one comparison checks all three
    .word 0                 ; PID of the last token
    .word 0xB001            ; CRC16 residue of a good packet
