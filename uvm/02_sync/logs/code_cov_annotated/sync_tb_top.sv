//      // verilator_coverage annotation
        module tb_top;
          import uvm_pkg::*;
          import sync_pkg::*;
 012122   logic clk = 0;
~000003   logic rst_n = 0;
 024241   always #10 clk = ~clk;
 000015   initial begin repeat (5) @(posedge clk); rst_n <= 1; end
 000003   initial vif.d = 16'hFFFF;            // input high during reset: the output must still be 0
          sync_if vif (clk, rst_n);
          pemu_sync #(.WIDTH(16)) dut (.clk(clk), .rst_n(rst_n), .d(vif.d), .q(vif.q));
 000003   initial begin
 000003     uvm_config_db#(virtual sync_if)::set(null, "*", "vif", vif);
 000003     run_test();
          end
        endmodule
        
