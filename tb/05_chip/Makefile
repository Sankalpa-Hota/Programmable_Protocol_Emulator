# Chip-level bench: the Tiny Tapeout top module through its real pins
TOPLEVEL    = tt_um_pemu_protocol_emulator
RTL_SOURCES = project.v pemu_slice.v pemu_engine.v pemu_fifo.v pemu_sync.v pemu_host_spi.v pemu_imem.v pemu_cg.v
MODULE      = test_chip
TESTS       = test_registers test_imem test_uart_out_of_a_pin test_ownership_and_oe test_control test_four_engines_random
BUGS        = BUG_PIN_LAST_OWNER
include ../common/cocotb.mk
