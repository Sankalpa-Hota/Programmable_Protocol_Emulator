module tb_top;
  import uvm_pkg::*;
  import sys_pkg::*;
  logic clk = 0;
  sys_if vif (clk);
  always begin #(vif.half_ns * 1ns) clk = ~clk; end
  tt_um_pemu_protocol_emulator dut (
      .ui_in(vif.ui_in), .uo_out(vif.uo_out), .uio_in(vif.uio_in), .uio_out(vif.uio_out), .uio_oe(vif.uio_oe),
      .ena(1'b1), .clk(clk), .rst_n(vif.rst_n));
  initial begin
    vif.rst_n = 0; vif.h_sck = 0; vif.h_csn = 1; vif.h_mosi = 0;
    vif.m_en = 0; vif.m_val = 0; vif.m_low = 0; vif.open_drain = 0;
    uvm_config_db#(virtual sys_if)::set(null, "*", "vif", vif);
    run_test();
  end
endmodule
