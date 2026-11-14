; SWD host (Arm Serial Wire Debug): one DP or AP transfer per request, LSB first, with turnaround and ACK.
; Pins: SWCLK = SIDE_BASE (side-set 1), SWDIO = OUT_BASE = SET_BASE = IN_BASE (SET_COUNT 1), with a pull-up.
; The host drives SWDIO while SWCLK is low and the target samples it on the rising edge. The target drives on
; the rising edge and this program samples while SWCLK falls. 4 ticks per SWCLK period.
; Configuration: OUT_RIGHT=1, IN_RIGHT=1, AUTOPULL=1, PULL_THRESH=16, AUTOPUSH=1, PUSH_THRESH=16.
; Host, per transfer: push the 8-bit request (start, APnDP, RnW, A2, A3, parity, stop, park) in bits 7:0 with
;   bit 8 = 1 for a read. For a write then push data[15:0], data[31:16] and the even parity of the data in bit 0.
;   Pop the ACK (3 bits, 1 = OK); for a read then pop data[15:0], data[31:16] and the target's parity bit.
;   The host checks the read parity and stops after an ACK other than OK.
.program swd
.side_set 1
.wrap_target
    pull block          side 0
    set pindirs, 1      side 0      ; host drives SWDIO
    set x, 7            side 0
req:
    out pins, 1         side 0 [1]  ; request bit, SWCLK low
    jmp x-- req         side 1 [1]  ; rising edge: the target samples
    out y, 1            side 0      ; 1 for a read
    set pindirs, 0      side 0      ; release SWDIO for the turnaround
    nop                 side 1 [1]  ; turnaround clock
    set x, 2            side 0
ack:
    nop                 side 1 [1]  ; rising edge: the target drives the next ACK bit
    in pins, 1          side 0      ; sample as SWCLK falls
    jmp x-- ack         side 0
    push block          side 0      ; ACK, first bit in bit 0
    jmp !y write        side 0
    set x, 32           side 0      ; 32 data bits and the parity bit
rdbit:
    nop                 side 1 [1]
    in pins, 1          side 0      ; autopush after 16 and 32 bits
    jmp x-- rdbit       side 0
    push block          side 0      ; the parity bit
    nop                 side 1 [1]  ; turnaround back to the host
    jmp idle            side 0
write:
    nop                 side 1 [1]  ; turnaround back to the host
    set pindirs, 1      side 0
    pull block          side 0      ; data[15:0]
    set x, 32           side 0
wrbit:
    out pins, 1         side 0 [1]  ; autopull refills data[31:16], then the parity word
    jmp x-- wrbit       side 1 [1]
idle:
    set pindirs, 1      side 0
    set pins, 0         side 0 [3]  ; idle cycle with SWDIO low
.wrap
