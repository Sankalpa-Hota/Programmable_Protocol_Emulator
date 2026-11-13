module tb_top;
  import uvm_pkg::*;
  import fifo_pkg::*;
  logic clk = 0;
  logic rst_n = 0;
  always #10 clk = ~clk;
  initial begin repeat (5) @(posedge clk); rst_n <= 1; end

  fifo_if vif (clk, rst_n);
  pemu_fifo dut (.clk(clk), .rst_n(rst_n), .clear(vif.clear), .push(vif.push), .din(vif.din),
                 .pop(vif.pop), .dout(vif.dout), .full(vif.full), .empty(vif.empty));

  initial begin
    uvm_config_db#(virtual fifo_if)::set(null, "*", "vif", vif);
    run_test();
  end
endmodule
