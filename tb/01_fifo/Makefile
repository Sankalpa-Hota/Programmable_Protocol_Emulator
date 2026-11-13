# IP-level bench: pemu_fifo
TOPLEVEL    = pemu_fifo
RTL_SOURCES = pemu_fifo.v pemu_cg.v
MODULE      = test_fifo
TESTS       = test_smoke test_corners test_random
BUGS        = BUG_FIFO_PUSH_FULL BUG_FIFO_COUNT
BUG_TESTS   = test_corners|test_random
include ../common/cocotb.mk
