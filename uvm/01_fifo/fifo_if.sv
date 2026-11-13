interface fifo_if (input logic clk, input logic rst_n);
  logic        clear, push, pop;
  logic [15:0] din;
  logic [15:0] dout;
  logic        full, empty;
endinterface
