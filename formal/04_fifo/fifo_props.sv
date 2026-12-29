// Free-input harness for pemu_fifo; the properties are inside the FIFO (fifo_internal.vh).
module fifo_props (input wire clk, input wire rst_n, input wire clear, input wire push, input wire [15:0] din,
                   input wire pop);
  wire [15:0] dout;
  wire full, empty;
  wire [3:0] level;
  pemu_fifo dut (.clk(clk), .rst_n(rst_n), .clear(clear), .push(push), .din(din), .pop(pop),
                 .dout(dout), .full(full), .empty(empty), .level(level));
endmodule
