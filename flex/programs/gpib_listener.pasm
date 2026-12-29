; IEEE 488 (GPIB) listener, bus address 4: takes part in every handshake, follows the listen and unlisten commands and
; gives the host the data bytes meant for it, with bit 8 = EOI (last byte). A host that is slow holds the bus.
; IN_BASE = pin 0 = DIO1..DIO8 (low = 1), DAV = pin 11, ATN = 12, EOI = 13. SET_BASE = 14: NRFD, NDAC (SET_COUNT 2).
.program gpib_listener
.wrap_target
    set pins, 1             ; ready for data, not accepted yet
    wait 0 pin 11
    set pins, 0
    mov osr, ~pins
    out null, 2
    out y, 1                ; EOI
    out x, 1                ; ATN: command
    out null, 4
    mem seek 0 own
    jmp !x data
    mov isr, null
    out x, 8
    ldi y, 0x24
    jmp x!=y not_mla
    mov isr, ~null          ; listen address 4
    jmp keep
not_mla:
    ldi y, 0x3F
    jmp x!=y done           ; unlisten
keep:
    mem write own
    jmp done
data:
    in y, 8
    out x, 8
    in x, 8
    mem read own
    mov x, osr
    jmp !x skip
    push block
skip:
    mov isr, null
done:
    set pins, 2             ; accepted
    wait 1 pin 11
.wrap
.data
    .word 0
