// Free-input harness for pemu_host_spi (SPI pins, register and memory read data, FIFO flags are free).
module spi_props (input wire clk, input wire rst_n, input wire sck, input wire csn, input wire mosi,
                  input wire [15:0] reg_rdata, input wire [15:0] imem_rdata, input wire [3:0] tx_full,
                  input wire [63:0] rx_rdata, input wire [3:0] rx_empty);
  wire miso, reg_we, imem_we, imem_re, err_set;
  wire [7:0] reg_addr;
  wire [9:0] imem_addr;
  wire [15:0] reg_wdata, imem_wdata, tx_wdata;
  wire [3:0] tx_push, rx_pop;
  pemu_host_spi dut (.clk(clk), .rst_n(rst_n), .sck(sck), .csn(csn), .mosi(mosi), .miso(miso),
      .reg_we(reg_we), .reg_addr(reg_addr), .reg_wdata(reg_wdata), .reg_rdata(reg_rdata),
      .imem_we(imem_we), .imem_addr(imem_addr), .imem_re(imem_re), .imem_wdata(imem_wdata), .imem_rdata(imem_rdata),
      .tx_push(tx_push), .tx_wdata(tx_wdata), .tx_full(tx_full), .rx_pop(rx_pop), .rx_rdata(rx_rdata),
      .rx_empty(rx_empty), .err_set(err_set));
endmodule
