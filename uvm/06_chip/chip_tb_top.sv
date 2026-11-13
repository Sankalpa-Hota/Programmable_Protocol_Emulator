module tb_top;
  import uvm_pkg::*;
  import chip_pkg::*;
  `include "uvm_macros.svh"
  logic clk = 0;
  logic rst_n = 0;
  always #10 clk = ~clk;
  initial begin repeat (5) @(posedge clk); rst_n <= 1; end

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

  initial begin
    string root;
    if (!$value$plusargs("PEMU_ROOT=%s", root)) root = ".";
    void'(py_exec("import os, sys\nsys.path.insert(0, os.path.join(os.environ.get('PEMU_ROOT', '.'), 'uvm', '06_chip'))\nfrom chip_observer import *\no = Obs()\n"));
  end

  always @(negedge clk) if (rst_n && chip_globals::obs_on) begin
    string s, err;
    if (chip_globals::obs_cycles > 0) begin
      s = $sformatf("o.compare([%s,%s,%s,%s], %0d, %0d, %0d, %0d, [%0d,%0d,%0d,%0d])",
                    `ENG_STATE(0), `ENG_STATE(1), `ENG_STATE(2), `ENG_STATE(3), dut.irq, vif.uio_out, vif.uio_oe, vif.uo_out,
                    dut.eng[0].u_slice.r_own, dut.eng[1].u_slice.r_own, dut.eng[2].u_slice.r_own, dut.eng[3].u_slice.r_own);
      void'(py_exec(s));
    end
    s = $sformatf("o.step([%s,%s,%s,%s], %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d, %0d)",
                  `ENG_CFG(0), `ENG_CFG(1), `ENG_CFG(2), `ENG_CFG(3), dut.imem_we, dut.imem_blocked, dut.imem_addr,
                  dut.imem_wdata, dut.en, dut.en_run, dut.host_here, dut.restart, dut.fclear, dut.tx_push, dut.rx_pop,
                  dut.tx_wdata, dut.pins, dut.irq, dut.wr_irq, dut.reg_wdata);
    void'(py_exec(s));
    err = py_eval_str("o.take()");
    chip_globals::obs_cycles++;
    chip_globals::obs_checks = int'(py_eval_int("o.checks"));
    chip_globals::mem_ops = int'(py_eval_int("o.mem_ops"));
    if (err != "") begin
      chip_globals::obs_errors++;
      `uvm_error("OBS", err)
    end
  end

  initial begin
    uvm_config_db#(virtual chip_if)::set(null, "*", "vif", vif);
    run_test();
  end
endmodule
