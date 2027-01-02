# Shared build and run rules for the PEMU UVM benches (Verilator + UVM).
# Each bench Makefile sets MOD, RTL, TB_FILES, TESTS, SEEDS and includes this file.
#   make regress        every test x every seed, logs in logs/, merged coverage in logs/coverage_merged.txt
#   make bugs           rebuild with each planted BUG_* define; the named test must fail
ROOT     := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../..)
UVM_HOME ?= $(ROOT)/uvm/lib
TEST     ?= $(firstword $(TESTS))
SEED     ?= 1
TIMEOUT  ?= 200000000
DEFS     ?=
BUILD_JOBS ?= 8
# Build parameters (see src/project.v), e.g. PARAMS="NUM_ENGINES=2 FIFO_DEPTH=8": given to tb_top as -G
# and to the reference model as PEMU_<name>. A non-default set builds and logs in its own directories.
PARAMS   ?=
_empty   :=
_sp      := $(_empty) $(_empty)
PTAG     := $(subst =,,$(subst $(_sp),_,$(strip $(PARAMS))))
$(foreach p,$(PARAMS),$(eval export PEMU_$(p)))
LOGDIR   := logs$(if $(PTAG),_$(PTAG))
OBJ      := obj_dir$(if $(BUG),_$(BUG))$(if $(PTAG),_$(PTAG))

# Embedded Python for the DPI-C bridge (reference model, assembler): the project's Python 3.11.
# (VENV as for the cocotb benches: the repo's .venv unless set on the command line)
VENV     ?= $(ROOT)/.venv
PYBIN    ?= $(shell python3 -c "import os;print(os.path.realpath('$(VENV)/bin/python3'))" 2>/dev/null)
PYCONFIG ?= $(PYBIN)-config
PYLIBDIR := $(dir $(PYBIN))../lib
PY_CFLAGS  = $(shell $(PYCONFIG) --includes 2>/dev/null)
PY_LDFLAGS = -L$(PYLIBDIR) -Wl,-rpath,$(PYLIBDIR) $(shell $(PYCONFIG) --embed --ldflags 2>/dev/null)
DPI_SRC  = $(if $(USE_PY),$(ROOT)/uvm/common/pemu_py_dpi.cc)
DPI_FLAGS = $(if $(USE_PY),-CFLAGS "$(PY_CFLAGS)" -LDFLAGS "$(PY_LDFLAGS)")
export PEMU_ROOT := $(ROOT)

# Code coverage of the RTL (line, branch, toggle): on by default, CODE_COV=0 to switch off.
CODE_COV ?= 1
# newer Verilator versions count branches only with a switch of their own
COV_BRANCH := $(shell verilator --help 2>/dev/null | grep -o -m1 -e '--coverage-branch' | head -1)
COV_FLAGS = $(if $(filter 1,$(CODE_COV)),--coverage-line $(COV_BRANCH) --coverage-toggle --coverage-max-width 64)

# Gate-level run: GL=1. The chip and system benches use the post-PnR netlist (GL_NETLIST); a block bench
# sets GL_RTL to its synthesised blocks from uvm/gls/build_blocks.sh (and keeps its RTL test wrapper).
# Cells from uvm/gls/gen_cells.py, the SRAM functional model; no code coverage (no source lines).
ifeq ($(GL),1)
GL_NETLIST ?= $(ROOT)/uvm/gls/gate_level_netlist.v
GL_CELLS   ?= $(ROOT)/uvm/gls/cells_gl.v
RTL      := $(if $(GL_RTL),$(GL_RTL),$(GL_NETLIST)) $(GL_CELLS) $(ROOT)/test/models/RM_IHPSG13_1P_256x16_c2_bm_bist.v $(ROOT)/test/models/RM_IHPSG13_1P_core_behavioral_bm_bist.v
DEFS     += +define+GL +define+FUNCTIONAL
CODE_COV := 0
LOGDIR   := logs_gl
OBJ      := obj_dir_gl
endif

VFLAGS = --binary -j $(BUILD_JOBS) --timing --assert --timescale 1ns/1ps -Wno-fatal -Wno-lint -Wno-style $(DPI_FLAGS) $(COV_FLAGS) \
         +define+UVM_NO_DPI +define+SIM +define+PEMU_IMEM_FLOPS $(DEFS) $(addprefix -G,$(PARAMS)) \
         +incdir+$(UVM_HOME) +incdir+. +incdir+$(ROOT)/uvm/common +incdir+$(ROOT)/src \
         --Mdir $(OBJ) --top-module tb_top -o vtb

.PHONY: build run regress bug clean

$(OBJ)/vtb: $(RTL) $(TB_FILES) $(wildcard *.sv *.svh) $(wildcard $(ROOT)/uvm/common/*.sv $(ROOT)/uvm/common/*.svh)
	@echo "building $(MOD) $(DEFS)"; verilator $(VFLAGS) $(UVM_HOME)/uvm_pkg.sv $(RTL) $(TB_FILES) $(DPI_SRC) > build.log 2>&1 || (tail -40 build.log; exit 1)

build: $(OBJ)/vtb

run: build
	@mkdir -p $(LOGDIR)
	@./$(OBJ)/vtb +UVM_TESTNAME=$(TEST) +verilator+seed+$(SEED) +UVM_TIMEOUT=$(TIMEOUT),NO \
	  +verilator+coverage+file+$(LOGDIR)/$(TEST)_s$(SEED).cov.dat \
	  > $(LOGDIR)/$(TEST)_s$(SEED).log 2>&1 ; \
	perl -pi -e 's|\Q$(ROOT)\E|.|g' $(LOGDIR)/$(TEST)_s$(SEED).log ; \
	$(ROOT)/uvm/common/check_log.sh $(LOGDIR)/$(TEST)_s$(SEED).log

regress: build
	@mkdir -p $(LOGDIR); rm -f $(LOGDIR)/regress.txt
	@for t in $(TESTS); do for s in $(SEEDS); do \
	  $(MAKE) -s run TEST=$$t SEED=$$s | tee -a $(LOGDIR)/regress.txt; done; done
	@python3 $(ROOT)/uvm/common/merge_coverage.py $(LOGDIR) | tee -a $(LOGDIR)/regress.txt
	@if ls $(LOGDIR)/*.cov.dat >/dev/null 2>&1; then python3 $(ROOT)/uvm/common/code_coverage.py $(LOGDIR) $(ROOT) | tee -a $(LOGDIR)/regress.txt; fi

# Planted-bug run: rebuild with a define that plants a known RTL bug; the test must FAIL.
bug:
	@mkdir -p $(LOGDIR)
	@$(MAKE) -s build DEFS=+define+$(BUG) BUG=$(BUG)
	@./obj_dir_$(BUG)/vtb +UVM_TESTNAME=$(TEST) +verilator+seed+1 +UVM_TIMEOUT=$(TIMEOUT),NO \
	  > $(LOGDIR)/bug_$(BUG).log 2>&1 ; \
	perl -pi -e 's|\Q$(ROOT)\E|.|g' $(LOGDIR)/bug_$(BUG).log ; \
	$(ROOT)/uvm/common/check_log.sh $(LOGDIR)/bug_$(BUG).log expect_fail | tee -a $(LOGDIR)/bugs.txt

# print a variable, for scripts/uvm_all.sh
print-%:
	@echo $($*)

clean:
	rm -rf obj_dir* build.log
