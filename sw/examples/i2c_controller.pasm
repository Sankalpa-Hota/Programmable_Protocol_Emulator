; I2C controller (open drain). 8 ticks per SCL period: CLKDIV + 1 = f_clk / (8 * f_scl).
; Pins: SDA = OUT_BASE = SET_BASE = IN_BASE (SET_COUNT 1), SCL = SIDE_BASE with SIDE_DIR = 1.
;   Both lines are only ever pulled low (direction 1) or released (direction 0): output values stay 0.
; Configuration: OUT_RIGHT=0 (MSB first), IN_RIGHT=0, no autopull / autopush.
; Host command word, MSB first:
;   [15:10] routine address (from this program's labels: start, rstart, write, read, stop)
;   for write: [9:2] = inverted data byte (a 0 bit pulls SDA low)
;   for read:  [9]   = 1 to answer ACK, 0 to answer NACK (last byte)
; Restart makes owned pins outputs (direction 1 = pulled low), so the first instruction releases both lines.
; Results pushed to the host: write gives the target's ACK bit (0 = ACK), read gives the data byte.
; SDA only changes one tick after SCL has fallen, never on the SCL edge itself.
; Clock stretching: after releasing SCL the program waits until SCL really is high.
.program i2c_controller
.side_set 1
.define SCL 5
    set pindirs, 0      side 0          ; restart made the owned pins outputs: release SDA (SCL by side-set)
idle:
    pull block          side 0          ; bus idle: SCL released
    out pc, 6           side 0
busy:
    pull block          side 1          ; inside a transfer: hold SCL low
    out pc, 6           side 1
rstart:
    set pindirs, 0      side 1 [3]      ; repeated START: release SDA while SCL is low
start:
    nop                 side 0 [3]      ; release SCL
    wait 1 pin SCL      side 0          ; (stretching)
    set pindirs, 1      side 0 [3]      ; SDA falls while SCL is high: START
    jmp busy            side 1 [3]
write:
    ldi x, 7            side 1
wbit:
    nop                 side 1          ; SCL low
    out pindirs, 1      side 1 [2]      ; data bit on SDA one tick after SCL fell; SCL low 4 ticks
    nop                 side 0          ; SCL released
    wait 1 pin SCL      side 0          ; (stretching)
    nop                 side 0
    jmp x-- wbit        side 0          ; SCL high 4 ticks
    nop                 side 1          ; SCL low
    set pindirs, 0      side 1 [2]      ; release SDA for the target's ACK
    nop                 side 0
    wait 1 pin SCL      side 0
    in pins, 1          side 0          ; target's ACK: 0 = ACK
    push block          side 0
    jmp busy            side 1
read:
    set pindirs, 0      side 1          ; target drives SDA
    ldi x, 7            side 1 [2]
rbit:
    nop                 side 0          ; SCL released
    wait 1 pin SCL      side 0
    in pins, 1          side 0          ; sample while SCL high
    jmp x-- rlow        side 0
    nop                 side 1          ; SCL low
    out pindirs, 1      side 1 [2]      ; our ACK / NACK one tick later
    nop                 side 0
    wait 1 pin SCL      side 0
    push block          side 0 [1]      ; deliver the byte
    nop                 side 1          ; SCL low
    set pindirs, 0      side 1          ; then release SDA
    jmp busy            side 1
rlow:
    jmp rbit            side 1 [3]      ; SCL low 4 ticks between bits
stop:
    set pindirs, 1      side 1 [3]      ; SDA low while SCL low
    nop                 side 0
    wait 1 pin SCL      side 0 [2]
    set pindirs, 0      side 0 [3]      ; SDA rises while SCL is high: STOP
    jmp idle            side 0
