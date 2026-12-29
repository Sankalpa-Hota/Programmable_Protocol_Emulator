MOD      = 06_chip
USE_PY   = 1
RTL      = $(addprefix ../../src/,project.v pemu_slice.v pemu_engine.v pemu_fifo.v pemu_sync.v pemu_host_spi.v pemu_imem.v pemu_cg.v)
TB_FILES = chip_if.sv chip_pkg.sv chip_tb_top.sv
TESTS    = chip_registers_test chip_imem_test chip_uart_out_of_a_pin_test chip_ownership_and_oe_test chip_control_test \
           chip_four_engines_random_test chip_host_error_test chip_restart_test chip_pbuf_test
SEEDS    = 1 2 3

include ../common/sim.mk

# the planted bug of the top level (block and engine bugs are run by their benches)
bugs:
	@rm -f logs/bugs.txt
	@$(MAKE) -s bug BUG=BUG_PIN_LAST_OWNER TEST=chip_ownership_and_oe_test CODE_COV=0
