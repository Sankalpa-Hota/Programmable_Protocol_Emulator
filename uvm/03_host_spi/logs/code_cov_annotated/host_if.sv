//      // verilator_coverage annotation
~1049451 interface host_if (input logic clk, input logic rst_n);
 065236   logic        sck, csn, mosi, miso;
 000120   logic [3:0]  tb_tx_pop, tb_tx_empty, tb_rx_push;
 000031   logic [63:0] tb_tx_data;
 000117   logic [15:0] tb_rx_data;
~000344   logic [7:0]  err_count;
        endinterface
        
