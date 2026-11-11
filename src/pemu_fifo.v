/*
 * Copyright (c) 2026 The PEMU team
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

// 4-entry, 16-bit synchronous FIFO. Push and pop may happen in the same cycle.
// The head entry is always visible on dout.
module pemu_fifo (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        clear,
    input  wire        push,
    input  wire [15:0] din,
    input  wire        pop,
    output wire [15:0] dout,
    output wire        full,
    output wire        empty
);

  reg [15:0] mem [0:3];
  reg [1:0]  rd_ptr;
  reg [1:0]  wr_ptr;
  reg [2:0]  count;

`ifdef BUG_FIFO_PUSH_FULL
  wire do_push = push;                  // planted bug: writes over the oldest entry when full
`else
  wire do_push = push && !full;
`endif
  wire do_pop  = pop && !empty;

  assign full  = (count == 3'd4);
  assign empty = (count == 3'd0);
  assign dout  = mem[rd_ptr];

  always @(posedge clk) begin
    if (!rst_n) begin
      rd_ptr <= 2'd0;
      wr_ptr <= 2'd0;
      count  <= 3'd0;
      mem[0] <= 16'd0;
      mem[1] <= 16'd0;
      mem[2] <= 16'd0;
      mem[3] <= 16'd0;
    end else if (clear) begin
      rd_ptr <= 2'd0;
      wr_ptr <= 2'd0;
      count  <= 3'd0;
    end else begin
      if (do_push) begin
        mem[wr_ptr] <= din;
        wr_ptr      <= wr_ptr + 2'd1;
      end
      if (do_pop) begin
        rd_ptr <= rd_ptr + 2'd1;
      end
`ifdef BUG_FIFO_COUNT
      if (do_push) begin                // planted bug: a simultaneous push and pop is counted as a push
`else
      if (do_push && !do_pop) begin
`endif
        count <= count + 3'd1;
      end else if (do_pop && !do_push) begin
        count <= count - 3'd1;
      end
    end
  end

endmodule
