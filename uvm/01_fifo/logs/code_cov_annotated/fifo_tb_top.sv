//      // verilator_coverage annotation
        module tb_top;
          import uvm_pkg::*;
          import fifo_pkg::*;
 007764   logic clk = 0;
~000006   logic rst_n = 0;
 015528   always #10 clk = ~clk;
 000030   initial begin repeat (5) @(posedge clk); rst_n <= 1; end
        
          fifo_if vif (clk, rst_n);
          pemu_fifo dut (.clk(clk), .rst_n(rst_n), .clear(vif.clear), .push(vif.push), .din(vif.din),
                         .pop(vif.pop), .dout(vif.dout), .full(vif.full), .empty(vif.empty));
        
 000006   initial begin
 000006     uvm_config_db#(virtual fifo_if)::set(null, "*", "vif", vif);
 000006     run_test();
          end
        endmodule
        
