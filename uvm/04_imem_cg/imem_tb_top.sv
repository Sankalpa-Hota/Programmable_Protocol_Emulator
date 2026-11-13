module tb_top;
  import uvm_pkg::*;
  import imem_pkg::*;
  logic clk = 0;
  logic rst_n = 0;
  always #10 clk = ~clk;
  initial begin repeat (5) @(posedge clk); rst_n <= 1; end
  imem_if vif (clk, rst_n);
  pemu_imem u_mem (.clk(clk), .addr(vif.addr), .ren(vif.ren), .wen(vif.wen), .wdata(vif.wdata), .rdata(vif.rdata));
  pemu_cg   u_cg  (.clk(clk), .en(vif.en), .gclk(vif.gclk));
  initial begin
    uvm_config_db#(virtual imem_if)::set(null, "*", "vif", vif);
    run_test();
  end
endmodule
