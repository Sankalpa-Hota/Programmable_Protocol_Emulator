module tb_top;
  parameter NUM_ENGINES    = 4;   // build parameters (see src/project.v), set with -G from PARAMS
  parameter FIFO_DEPTH     = 4;
  parameter HAS_PBUF       = 1;
  parameter HAS_LINE_CODER = 1;
  parameter HAS_CRC        = 1;
  parameter CLKDIV_WIDTH   = 16;
  import uvm_pkg::*;
  import chip_pkg::*;
  `include "uvm_macros.svh"
  logic clk = 0;
  logic rst_n = 0;
  always #10 clk = ~clk;
  initial begin repeat (5) @(posedge clk); rst_n <= 1; end

  chip_if vif (clk, rst_n);
`ifdef GL
  tt_um_pemu_protocol_emulator dut (.ui_in(vif.ui_in), .uo_out(vif.uo_out), .uio_in(vif.uio_in), .uio_out(vif.uio_out),
                                    .uio_oe(vif.uio_oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));
`else
  tt_um_pemu_protocol_emulator #(.NUM_ENGINES(NUM_ENGINES), .FIFO_DEPTH(FIFO_DEPTH), .HAS_PBUF(HAS_PBUF), .HAS_LINE_CODER(HAS_LINE_CODER), .HAS_CRC(HAS_CRC), .CLKDIV_WIDTH(CLKDIV_WIDTH)) dut (.ui_in(vif.ui_in), .uo_out(vif.uo_out), .uio_in(vif.uio_in), .uio_out(vif.uio_out),
                                    .uio_oe(vif.uio_oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));

`endif

`ifndef GL  // the observer reads internal registers, which the post-PnR netlist does not keep by name
  // ---------------- chip observer: four reference models stepped every clock (DPI-C Python bridge) ----------------
  // per-engine values seen by the observer; an engine left out of the build reads 0
  logic [63:0] st_v [4][10];
  logic [63:0] cf_v [4][11];
  for (genvar E = 0; E < 4; E++) begin : g_obs
    if (E < NUM_ENGINES) begin : on
      assign st_v[E][0] = 64'(dut.eng[E].u_slice.u_eng.pc);
      assign st_v[E][1] = 64'(dut.eng[E].u_slice.u_eng.x);
      assign st_v[E][2] = 64'(dut.eng[E].u_slice.u_eng.y);
      assign st_v[E][3] = 64'(dut.eng[E].u_slice.u_eng.osr);
      assign st_v[E][4] = 64'(dut.eng[E].u_slice.u_eng.isr);
      assign st_v[E][5] = 64'(dut.eng[E].u_slice.u_eng.timer);
      assign st_v[E][6] = 64'(dut.eng[E].u_slice.u_eng.crc);
      assign st_v[E][7] = 64'(dut.eng[E].u_slice.u_eng.pins_out);
      assign st_v[E][8] = 64'(dut.eng[E].u_slice.u_eng.pins_dir);
      assign st_v[E][9] = 64'(dut.eng[E].u_slice.u_eng.stall_q);
      assign cf_v[E][0] = 64'(dut.eng[E].u_slice.r_clkdiv);
      assign cf_v[E][1] = 64'(dut.eng[E].u_slice.r_wrap);
      assign cf_v[E][2] = 64'(dut.eng[E].u_slice.r_start);
      assign cf_v[E][3] = 64'(dut.eng[E].u_slice.r_outcfg);
      assign cf_v[E][4] = 64'(dut.eng[E].u_slice.r_setcfg);
      assign cf_v[E][5] = 64'(dut.eng[E].u_slice.r_side);
      assign cf_v[E][6] = 64'(dut.eng[E].u_slice.r_incfg);
      assign cf_v[E][7] = 64'(dut.eng[E].u_slice.r_shift);
      assign cf_v[E][8] = 64'(dut.eng[E].u_slice.r_poly);
      assign cf_v[E][9] = 64'(dut.eng[E].u_slice.r_own);
      assign cf_v[E][10] = 64'(dut.eng[E].u_slice.r_ev);
    end else begin : off
      for (genvar k = 0; k < 10; k++) assign st_v[E][k] = 64'd0;
      for (genvar k = 0; k < 11; k++) assign cf_v[E][k] = 64'd0;
    end
  end
`define ENG_STATE(E) $sformatf("[%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d]", st_v[E][0], st_v[E][1], st_v[E][2], st_v[E][3], st_v[E][4], st_v[E][5], st_v[E][6], st_v[E][7], st_v[E][8], st_v[E][9])
`define ENG_CFG(E) $sformatf("[%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d,%0d]", cf_v[E][0], cf_v[E][1], cf_v[E][2], cf_v[E][3], cf_v[E][4], cf_v[E][5], cf_v[E][6], cf_v[E][7], cf_v[E][8], cf_v[E][9], cf_v[E][10])

`endif

  initial begin
    string root;
    if (!$value$plusargs("PEMU_ROOT=%s", root)) root = ".";
    void'(py_exec("import os, sys\nsys.path.insert(0, os.path.join(os.environ.get('PEMU_ROOT', '.'), 'uvm', '06_chip'))\nfrom chip_observer import *\no = Obs()\n"));
  end

`ifndef GL
  always @(negedge clk) if (rst_n && chip_globals::obs_on) begin
    string s, err;
    if (chip_globals::obs_cycles > 0) begin
      s = $sformatf("o.compare([%s,%s,%s,%s], %0d, %0d, %0d, %0d, [%0d,%0d,%0d,%0d])",
                    `ENG_STATE(0), `ENG_STATE(1), `ENG_STATE(2), `ENG_STATE(3), dut.irq, vif.uio_out, vif.uio_oe, vif.uo_out,
                    cf_v[0][9], cf_v[1][9], cf_v[2][9], cf_v[3][9]);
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

`endif

  initial begin
    uvm_config_db#(virtual chip_if)::set(null, "*", "vif", vif);
    run_test();
  end
endmodule
