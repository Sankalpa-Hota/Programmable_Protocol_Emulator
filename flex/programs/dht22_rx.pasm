; DHT22 / AM2302 humidity and temperature sensor: one open-drain wire. The host asks with any word; the answer is
; 40 bits: humidity (16), temperature (16), checksum (8). One tick = 1 us, SET_BASE = IN_BASE = wire, MSB first,
; AUTOPUSH (16), REL_START.
.program dht22_rx
.wrap_target
    pull block
    set pins, 0
    set pindirs, 1
    ldi x, 249              ; 2 ms low: request
req:
    jmp x-- req     [7]
    set pindirs, 0
    wait 1 inpin 0
    wait 0 inpin 0          ; the sensor answers: 80 us low, 80 us high
    wait 1 inpin 0
    wait 0 inpin 0
    set y, 39
bit:
    wait 1 inpin 0
    set x, 10
half:
    jmp x-- half    [3]     ; 45 us after the edge: 0 is over (26 us), 1 is not (70 us)
    in pins, 1
    wait 0 inpin 0
    jmp y-- bit
    wait 1 inpin 0
    push block
.wrap
