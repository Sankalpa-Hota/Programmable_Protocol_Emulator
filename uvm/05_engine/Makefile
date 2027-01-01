MOD      = 05_engine
USE_PY   = 1
RTL      = ../../src/pemu_engine.v ../../src/pemu_fifo.v ../../src/pemu_imem.v ../../src/pemu_cg.v ../../tb/03_engine/tb_engine.v
TB_FILES = eng_if.sv eng_pkg.sv eng_tb_top.sv
# the tests of the cocotb engine bench (same names) and the tests added for UVM
TESTS    = test_uart_tx test_jmp_and_regs test_shift_justify test_side_set_delay test_wait_irq_timer test_crc16_usb \
           test_wrap_restart_clkdiv test_event_vector test_osre_loop test_fifo_backpressure test_coder_usb_tx \
           test_coder_manchester test_coder_usb_rx test_coder_manchester_rx test_fractional_divider test_mov_counters \
           test_coder_se0 test_mem_buffer test_random \
           test_buffer_unlent test_sv_random test_manch_rx_rates test_nrzi_rx_rates test_push_full_and_drain \
           test_far_call test_arithmetic test_arithmetic_crc test_jmp_fifo_level test_own_memory test_timeout test_tick_from_pin test_stuff_violation
SEEDS    = 1 2 3
# planted bugs of the cocotb engine bench; each must make at least one test fail
BUGS     = BUG_XDEC_BEFORE_TEST BUG_OSRE_COND BUG_EDGE_AS_LEVEL BUG_IRQ_WAIT_NO_CLEAR BUG_NO_PULL_JUSTIFY \
           BUG_AUTOPUSH_NO_STALL BUG_CRC_MSB_ORDER BUG_WRAP_IGNORED BUG_SIDE_ONLY_ON_DONE BUG_DELAY_EXTRA \
           BUG_EVENT_LEVEL BUG_NRZI_INVERT BUG_STUFF_LATE BUG_DESTUFF_KEEP BUG_MANCH_PHASE BUG_EVENT_NO_ONESHOT \
           BUG_MEM_READ_EARLY BUG_MANCH_RX_NO_WINDOW BUG_OUT_PHASE_EVERY_CLOCK BUG_OWN_MEM_NO_WAIT BUG_BORROW_INVERT

GL_RTL   = $(ROOT)/uvm/gls/blocks/pemu_engine.v $(ROOT)/uvm/gls/blocks/pemu_imem.v ../../tb/03_engine/tb_engine.v   # gate-level view, GL=1

include ../common/sim.mk

# extra seeds for the random tests (the cocotb bench ran test_random with 8 seeds)
regress_random:
	@for s in 4 5 6 7 8; do for t in test_random test_sv_random; do \
	  $(MAKE) -s run TEST=$$t SEED=$$s | tee -a $(LOGDIR)/regress.txt; done; done

# For each planted bug: rebuild with the bug, run the tests in order until one fails (that test is the catcher).
bugs:
	@mkdir -p $(LOGDIR); rm -f $(LOGDIR)/bugs.txt
	@for b in $(BUGS); do \
	  $(MAKE) -s build DEFS=+define+$$b BUG=$$b CODE_COV=0 >/dev/null 2>&1 || { echo "BUILD FAILED $$b" | tee -a $(LOGDIR)/bugs.txt; continue; }; \
	  caught=""; \
	  for t in $(TESTS); do \
	    ./obj_dir_$$b/vtb +UVM_TESTNAME=$$t +verilator+seed+1 +UVM_TIMEOUT=$(TIMEOUT),NO > $(LOGDIR)/bug_$$b.log 2>&1; \
	    perl -pi -e 's|\Q$(ROOT)\E|.|g' $(LOGDIR)/bug_$$b.log; \
	    if [ "$$($(ROOT)/uvm/common/check_log.sh $(LOGDIR)/bug_$$b.log | cut -c1-4)" = "FAIL" ]; then caught=$$t; break; fi; \
	  done; \
	  if [ -n "$$caught" ]; then echo "BUG CAUGHT  $$b by $$caught" | tee -a $(LOGDIR)/bugs.txt; \
	  else echo "BUG MISSED  $$b" | tee -a $(LOGDIR)/bugs.txt; fi; \
	  rm -rf obj_dir_$$b; \
	done
