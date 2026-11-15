MOD      = 01_fifo
RTL      = ../../src/pemu_fifo.v ../../src/pemu_cg.v
TB_FILES = fifo_if.sv fifo_pkg.sv fifo_tb_top.sv
TESTS    = fifo_rand_test fifo_error_test
SEEDS    = 1 2 3

GL_RTL   = $(ROOT)/uvm/gls/blocks/pemu_fifo.v   # gate-level view, GL=1

include ../common/sim.mk

bugs:
	@rm -f logs/bugs.txt
	@$(MAKE) -s bug BUG=BUG_FIFO_PUSH_FULL TEST=fifo_error_test
	@$(MAKE) -s bug BUG=BUG_FIFO_COUNT     TEST=fifo_rand_test
