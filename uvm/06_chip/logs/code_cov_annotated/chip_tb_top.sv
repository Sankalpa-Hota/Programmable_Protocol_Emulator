//      // verilator_coverage annotation
        module tb_top;
          import uvm_pkg::*;
          import chip_pkg::*;
          `include "uvm_macros.svh"
 886687   logic clk = 0;
~000027   logic rst_n = 0;
 1773374   always #10 clk = ~clk;
 000135   initial begin repeat (5) @(posedge clk); rst_n <= 1; end
        
          chip_if vif (clk, rst_n);
          tt_um_pemu_protocol_emulator dut (.ui_in(vif.ui_in), .uo_out(vif.uo_out), .uio_in(vif.uio_in), .uio_out(vif.uio_out),
                                            .uio_oe(vif.uio_oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));
        
          // ---------------- chip observer: four reference models stepped every clock (DPI-C Python bridge) ----------------
        `define ENG_STATE(E) $sformatf("[%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d]", \
            dut.eng[E].u_slice.u_eng.pc, dut.eng[E].u_slice.u_eng.x, dut.eng[E].u_slice.u_eng.y, dut.eng[E].u_slice.u_eng.osr, \
            dut.eng[E].u_slice.u_eng.isr, dut.eng[E].u_slice.u_eng.timer, dut.eng[E].u_slice.u_eng.crc, \
            dut.eng[E].u_slice.u_eng.pins_out, dut.eng[E].u_slice.u_eng.pins_dir, dut.eng[E].u_slice.u_eng.stall_q)
        `define ENG_CFG(E) $sformatf("[%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d]", \
            dut.eng[E].u_slice.r_clkdiv, dut.eng[E].u_slice.r_wrap, dut.eng[E].u_slice.r_start, dut.eng[E].u_slice.r_outcfg, \
            dut.eng[E].u_slice.r_setcfg, dut.eng[E].u_slice.r_side, dut.eng[E].u_slice.r_incfg, dut.eng[E].u_slice.r_shift, \
            dut.eng[E].u_slice.r_poly, dut.eng[E].u_slice.r_own, dut.eng[E].u_slice.r_ev)
        
 000027   initial begin
 000027     string root;
~000027     if (!$value$plusargs("PEMU_ROOT=%s", root)) root = ".";
 000027     void'(py_exec("import os, sys\nsys.path.insert(0, os.path.join(os.environ.get('PEMU_ROOT', '.'), 'uvm', '06_chip'))\nfrom chip_observer import *\no = Obs()\n"));
          end
        
 886687   always @(negedge clk) if (rst_n && chip_globals::obs_on) begin
 886579     string s, err;
 886552     if (chip_globals::obs_cycles > 0) begin
 886552       s = $sformatf("o.compare([%s,%s,%s,%s], %0d, %0d, %0d, %0d, [%0d,%0d,%0d,%0d])",
 886552                     `ENG_STATE(0), `ENG_STATE(1), `ENG_STATE(2), `ENG_STATE(3), dut.irq, vif.uio_out, vif.uio_oe, vif.uo_out,
 886552                     dut.eng[0].u_slice.r_own, dut.eng[1].u_slice.r_own, dut.eng[2].u_slice.r_own, dut.eng[3].u_slice.r_own);
 886552       void'(py_exec(s));
            end
 886579     s = $sformatf("o.step([%s,%s,%s,%s], %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d)",
 886579                   `ENG_CFG(0), `ENG_CFG(1), `ENG_CFG(2), `ENG_CFG(3), dut.imem_we, dut.imem_blocked, dut.imem_addr,
 886579                   dut.imem_wdata, dut.en, dut.en_run, dut.host_here, dut.restart, dut.fclear, dut.tx_push, dut.rx_pop,
 886579                   dut.tx_wdata, dut.pins, dut.irq, dut.wr_irq, dut.reg_wdata);
 886579     void'(py_exec(s));
 886579     err = py_eval_str("o.take()");
 886579     chip_globals::obs_cycles++;
 886579     chip_globals::obs_checks = int'(py_eval_int("o.checks"));
 886579     chip_globals::mem_ops = int'(py_eval_int("o.mem_ops"));
~886579     if (err != "") begin
%000000       chip_globals::obs_errors++;
%000000       `uvm_error("OBS", err)
            end
          end
        
 000027   initial begin
 000027     uvm_config_db#(virtual chip_if)::set(null, "*", "vif", vif);
 000027     run_test();
          end
        endmodule
        
