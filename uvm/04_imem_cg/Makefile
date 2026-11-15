MOD      = 04_imem_cg
RTL      = ../../src/pemu_imem.v ../../src/pemu_cg.v
TB_FILES = imem_if.sv imem_pkg.sv imem_tb_top.sv
TESTS    = imem_rand_test
SEEDS    = 1 2 3

GL_RTL   = $(ROOT)/uvm/gls/blocks/pemu_imem.v $(ROOT)/uvm/gls/blocks/pemu_cg.v   # gate-level view, GL=1

include ../common/sim.mk

bugs:
	@echo "no planted bugs in pemu_imem / pemu_cg" > logs/bugs.txt
