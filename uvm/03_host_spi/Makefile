MOD      = 03_host_spi
RTL      = ../../src/pemu_host_spi.v ../../src/pemu_sync.v ../../src/pemu_fifo.v ../../src/pemu_cg.v ../../tb/04_host_spi/tb_host.v
TB_FILES = host_if.sv host_pkg.sv host_tb_top.sv
TESTS    = host_rand_test host_error_test
SEEDS    = 1 2 3

GL_RTL   = $(ROOT)/uvm/gls/blocks/pemu_host_spi.v $(ROOT)/uvm/gls/blocks/pemu_sync3.v $(ROOT)/uvm/gls/blocks/pemu_fifo.v ../../tb/04_host_spi/tb_host.v   # gate-level view, GL=1

include ../common/sim.mk

bugs:
	@rm -f logs/bugs.txt
	@$(MAKE) -s bug BUG=BUG_SPI_SHIFT_EVERY_FALL TEST=host_rand_test
	@$(MAKE) -s bug BUG=BUG_SPI_NO_AUTOINC     TEST=host_rand_test
	@$(MAKE) -s bug BUG=BUG_SPI_CS_NORESET     TEST=host_error_test
	@$(MAKE) -s bug BUG=BUG_SPI_POP_ON_LOAD    TEST=host_error_test
