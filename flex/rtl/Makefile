# The flex cases on the chip top (src/project.v), through its real pins: make run TEST=test_case CASE=probe:swim
TOPLEVEL    = tt_um_pemu_protocol_emulator
RTL_SOURCES = project.v pemu_slice.v pemu_engine.v pemu_fifo.v pemu_sync.v pemu_host_spi.v pemu_imem.v pemu_cg.v
MODULE      = test_flex
TESTS       = test_case
include ../../tb/common/cocotb.mk
