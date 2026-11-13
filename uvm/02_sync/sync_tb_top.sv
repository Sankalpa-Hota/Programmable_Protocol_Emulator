module tb_top;
  import uvm_pkg::*;
  import sync_pkg::*;
  logic clk = 0;
  logic rst_n = 0;
  always #10 clk = ~clk;
  initial begin repeat (5) @(posedge clk); rst_n <= 1; end
  initial vif.d = 16'hFFFF;            // input high during reset: the output must still be 0
  sync_if vif (clk, rst_n);
  pemu_sync #(.WIDTH(16)) dut (.clk(clk), .rst_n(rst_n), .d(vif.d), .q(vif.q));
  initial begin
    uvm_config_db#(virtual sync_if)::set(null, "*", "vif", vif);
    run_test();
  end
endmodule
