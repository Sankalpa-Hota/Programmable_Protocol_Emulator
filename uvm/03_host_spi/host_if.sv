interface host_if (input logic clk, input logic rst_n);
  logic        sck, csn, mosi, miso;
  logic [3:0]  tb_tx_pop, tb_tx_empty, tb_rx_push;
  logic [63:0] tb_tx_data;
  logic [15:0] tb_rx_data;
  logic [7:0]  err_count;
endinterface
