# Waveform figures for the docs, from Verilator simulation of the whole chip.
#   make            build the harness, simulate every figure, check the decoded lines, write docs/img/waves/*.svg
#   make clean
ROOT  := $(abspath ../..)
VENV  ?= $(ROOT)/.venv
PY    ?= $(VENV)/bin/python3
OUT   := build
IMG   := ../img/waves
RTL   := $(addprefix $(ROOT)/src/,project.v pemu_slice.v pemu_engine.v pemu_fifo.v pemu_sync.v pemu_host_spi.v pemu_imem.v pemu_cg.v)
FIGS  := uart_tx spi_mode0 sideset_delay wait_edge tutorial_pulse

.PHONY: all clean
all: $(OUT)/Vtt_um_pemu_protocol_emulator
	$(PY) waves.py stim $(OUT)
	for f in $(FIGS); do $(OUT)/Vtt_um_pemu_protocol_emulator $(OUT)/$$f.stim $(OUT)/$$f.vcd > $(OUT)/$$f.marks || exit 1; done
	$(PY) waves.py check $(OUT)
	$(PY) waves.py svg $(OUT) $(IMG)

$(OUT)/Vtt_um_pemu_protocol_emulator: harness.cpp $(RTL)
	verilator --cc --exe --build -j 8 --trace -Wno-fatal -Wno-lint -Wno-style \
	  +define+SIM +define+PEMU_IMEM_FLOPS --top-module tt_um_pemu_protocol_emulator \
	  --Mdir $(OUT) $(RTL) harness.cpp > $(OUT).log 2>&1 || (tail -30 $(OUT).log; exit 1)

clean:
	rm -rf $(OUT) $(OUT).log
