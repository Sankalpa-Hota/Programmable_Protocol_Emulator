MOD      = 02_sync
RTL      = ../../src/pemu_sync.v
TB_FILES = sync_if.sv sync_pkg.sv sync_tb_top.sv
TESTS    = sync_rand_test
SEEDS    = 1 2 3

GL_RTL   = $(ROOT)/uvm/gls/blocks/pemu_sync16.v   # gate-level view, GL=1

include ../common/sim.mk

bugs:
	@rm -f logs/bugs.txt
	@$(MAKE) -s bug BUG=BUG_SYNC_ONE_STAGE TEST=sync_rand_test
