# Shared cocotb make rules for every testbench under tb/.
# A bench Makefile sets TOPLEVEL, TB_SOURCES, RTL_SOURCES, MODULE, TESTS, SEEDS, BUGS
# and then includes this file.
#
#   make regress        every test x every seed, one log per run in logs/
#   make run TEST=name  one test, SEED=n (default 1)
#   make bugs           rebuild with each planted BUG_* define and check it is caught
#   make clean

ROOT     := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../..)
VENV     ?= $(ROOT)/.venv
export PYTHONPATH := $(ROOT)/tb/common:$(ROOT)/sw:$(CURDIR)

SIM            ?= icarus
TOPLEVEL_LANG  ?= verilog
SEEDS          ?= 1 2 3
SEED           ?= 1
# the IHP SRAM simulation models (FUNCTIONAL view) are added for benches that use pemu_imem
SRAM_MODELS     = $(if $(findstring pemu_imem,$(RTL_SOURCES)),$(wildcard $(ROOT)/test/models/*.v))
VERILOG_SOURCES = $(addprefix $(ROOT)/src/,$(RTL_SOURCES)) $(addprefix $(CURDIR)/,$(TB_SOURCES)) $(SRAM_MODELS)
COCOTB_TEST_MODULES = $(MODULE)
COMPILE_ARGS   += -g2012 -I$(ROOT)/src -DFUNCTIONAL -DSIM $(DEFINES)
SIM_BUILD      ?= sim_build/rtl$(if $(BUG),_$(BUG))
ifneq ($(BUG),)
DEFINES        += -D$(BUG)
endif

export LOG_DIR  := $(CURDIR)/logs
export PEMU_BUG := $(BUG)

.PHONY: regress run bugs clean_all

regress:
	@mkdir -p logs; fail=0; \
	for t in $(TESTS); do for s in $(SEEDS); do \
	  PATH=$(VENV)/bin:$$PATH $(MAKE) -s run TEST=$$t SEED=$$s >/dev/null 2>&1; \
	  if grep -q "FAIL=0" logs/$${t}_s$${s}.log && grep -q "PASS=1" logs/$${t}_s$${s}.log; \
	  then echo "PASS  $${t} seed $${s}"; else echo "FAIL  $${t} seed $${s}"; fail=1; fi; \
	done; done; \
	python3 $(ROOT)/scripts/merge_coverage.py logs; exit $$fail

run:
	@mkdir -p logs
	@PEMU_TEST=$(TEST) PEMU_SEED=$(SEED) PATH=$(VENV)/bin:$$PATH $(MAKE) -s sim COCOTB_TEST_FILTER='$(TEST)$$$$' COCOTB_RANDOM_SEED=$(SEED) \
	  COCOTB_RESULTS_FILE=results_$(TEST).xml 2>&1 | tee logs/$(TEST)_s$(SEED).log | tail -n 3

bugs:
	@mkdir -p logs; bad=0; \
	for b in $(BUGS); do \
	  PEMU_TEST=bug_$$b PATH=$(VENV)/bin:$$PATH $(MAKE) -s sim BUG=$$b COCOTB_RANDOM_SEED=1 \
	    COCOTB_RESULTS_FILE=results_bug.xml > logs/bug_$$b.log 2>&1; \
	  if ! grep -q "TESTS=" logs/bug_$$b.log; then echo "  ERROR  $$b (bench did not run, see logs/bug_$$b.log)"; bad=1; \
	  elif grep -q "FAIL=0" logs/bug_$$b.log; then echo "  MISSED $$b"; bad=1; \
	  else echo "  CAUGHT $$b  ($$(grep -o 'FAIL=[0-9]*' logs/bug_$$b.log | tail -1), first: $$(grep -m1 -o 'MISMATCH[^\"]*' logs/bug_$$b.log | cut -c1-60))"; fi; \
	done; exit $$bad

clean_all:
	rm -rf sim_build logs results*.xml __pycache__

# cocotb's rules are only loaded when the venv is on PATH (the inner make calls below);
# the outer make just provides regress / run / bugs.
ifneq ($(findstring $(VENV)/bin,$(PATH)),)
include $(shell $(VENV)/bin/cocotb-config --makefiles)/Makefile.sim
endif
