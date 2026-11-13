# RTL issues found by the UVM benches

Issues the UVM benches found in the RTL. The RTL is not changed while the chip build is being signed off; each entry is fixed later and the bench is rerun.

| Bench | Issue | Status |
|---|---|---|
| 01_fifo | none found | |
| 02_sync | none found | |
| 03_host_spi | none found | |
| 04_imem_cg | none found | |

Every failure seen while the benches were written was traced to the testbench itself (a one-clock offset in the synchronizer checker, and data arrays that were never sized), not to the RTL.
