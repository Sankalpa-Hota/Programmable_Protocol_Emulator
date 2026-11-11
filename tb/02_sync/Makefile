# IP-level bench: pemu_sync (two-flop input synchronizer)
TOPLEVEL    = pemu_sync
RTL_SOURCES = pemu_sync.v
MODULE      = test_sync
TESTS       = test_latency test_random
BUGS        = BUG_SYNC_ONE_STAGE
BUG_TESTS   = test_latency|test_random
include ../common/cocotb.mk
