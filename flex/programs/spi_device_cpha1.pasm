.program spi_device_cpha1
; SPI device, modes 1 and 3: as spi_device_cpha0, but the data changes on the first edge.
idle:
    jmp idle
select:
    set event, 1                ; for the next chip select
    set tick, both
.wrap_target
    out pins, 1
    in pins, 1
.wrap
