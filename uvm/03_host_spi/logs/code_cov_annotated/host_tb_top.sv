//      // verilator_coverage annotation
        module tb_top;
          import uvm_pkg::*;
          import host_pkg::*;
 1049451   logic clk = 0;
~000006   logic rst_n = 0;
 2098902   always #10 clk = ~clk;
 000030   initial begin repeat (5) @(posedge clk); rst_n <= 1; end
          host_if vif (clk, rst_n);
          // The block-level wrapper of the host interface: synchronizer, register array, program memory and FIFOs
          tb_host dut (.clk(clk), .rst_n(rst_n), .sck(vif.sck), .csn(vif.csn), .mosi(vif.mosi), .miso(vif.miso),
                       .tb_tx_pop(vif.tb_tx_pop), .tb_tx_data(vif.tb_tx_data), .tb_tx_empty(vif.tb_tx_empty),
                       .tb_rx_push(vif.tb_rx_push), .tb_rx_data(vif.tb_rx_data), .err_count(vif.err_count));
 000006   initial begin
 000006     uvm_config_db#(virtual host_if)::set(null, "*", "vif", vif);
 000006     run_test();
          end
        endmodule
        
