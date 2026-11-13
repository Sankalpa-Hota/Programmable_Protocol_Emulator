# Block-level bench: pemu_host_spi (SPI target) behind the input synchronizer
TOPLEVEL    = tb_host
RTL_SOURCES = pemu_host_spi.v pemu_sync.v pemu_fifo.v pemu_cg.v
TB_SOURCES  = tb_host.v
MODULE      = test_host_spi
TESTS       = test_regs test_imem test_fifos test_pop_no_overread test_abort test_random
BUGS        = BUG_SPI_SHIFT_EVERY_FALL BUG_SPI_NO_AUTOINC BUG_SPI_CS_NORESET BUG_SPI_POP_ON_LOAD
include ../common/cocotb.mk
