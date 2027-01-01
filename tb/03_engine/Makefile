# Block-level bench: pemu_engine in lock step with the reference model
TOPLEVEL    = tb_engine
RTL_SOURCES = pemu_engine.v pemu_fifo.v pemu_imem.v pemu_cg.v
TB_SOURCES  = tb_engine.v
MODULE      = test_engine
TESTS       = test_uart_tx test_jmp_and_regs test_shift_justify test_side_set_delay test_wait_irq_timer test_crc16_usb test_wrap_restart_clkdiv test_event_vector test_osre_loop test_fifo_backpressure test_coder_usb_tx test_coder_manchester test_coder_usb_rx test_coder_manchester_rx test_fractional_divider test_mov_counters test_coder_se0 test_mem_buffer test_far_call test_arithmetic test_arithmetic_crc test_jmp_fifo_level test_own_memory test_timeout test_tick_from_pin test_stuff_violation test_random
SEEDS_RANDOM ?= 1 2 3 4 5 6 7 8
BUGS        = BUG_XDEC_BEFORE_TEST BUG_OSRE_COND BUG_EDGE_AS_LEVEL BUG_IRQ_WAIT_NO_CLEAR BUG_NO_PULL_JUSTIFY BUG_AUTOPUSH_NO_STALL BUG_CRC_MSB_ORDER BUG_WRAP_IGNORED BUG_SIDE_ONLY_ON_DONE BUG_DELAY_EXTRA BUG_EVENT_LEVEL BUG_NRZI_INVERT BUG_STUFF_LATE BUG_DESTUFF_KEEP BUG_MANCH_PHASE BUG_EVENT_NO_ONESHOT BUG_MEM_READ_EARLY BUG_MANCH_RX_NO_WINDOW BUG_OUT_PHASE_EVERY_CLOCK BUG_OWN_MEM_NO_WAIT BUG_BORROW_INVERT
BUG_TESTS   = test_uart_tx|test_jmp_and_regs|test_shift_justify|test_side_set_delay|test_wait_irq_timer|test_crc16_usb|test_wrap_restart_clkdiv|test_random
include ../common/cocotb.mk
