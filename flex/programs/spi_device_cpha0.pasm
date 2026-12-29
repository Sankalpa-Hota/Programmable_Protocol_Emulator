.program spi_device_cpha0
; SPI device, modes 0 and 2, both directions: ticks come from both edges of SCK (jmp_pin).
; Event: chip select falls. Words from the host go out on MISO; received bytes go to the host.
idle:
    jmp idle
select:
    out pins, 1                 ; the first bit is out before the first edge
    set event, 1                ; for the next chip select
    set tick, both
.wrap_target
    in pins, 1                  ; first edge
    out pins, 1                 ; second edge
.wrap
