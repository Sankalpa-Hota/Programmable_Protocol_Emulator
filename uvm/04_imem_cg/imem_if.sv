interface imem_if (input logic clk, input logic rst_n);
  logic [5:0]  addr;
  logic        ren, wen;
  logic [15:0] wdata, rdata;
  logic        en, gclk;          // clock gate: enable in, gated clock out
endinterface
