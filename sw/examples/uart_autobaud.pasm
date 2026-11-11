; UART auto-baud: measures the start bit of a 0x55 (or any odd byte) sync character with the
; cycle timer and pushes its length in system clocks. The host then sets
; CLKDIV = round(clocks / 8) - 1 and starts uart_rx. Both edges are seen through the same
; synchronizer, so the result is the true bit time to within one clock.
; Pins: IN_BASE = RX.
.program uart_autobaud
    wait 1 inpin 0          ; idle line first
    wait 0 edge 0           ; start bit begins
    mark
    wait 1 edge 0           ; start bit ends (bit 0 of an odd byte is 1)
    in timer, 16
    push block
end:
    jmp end
