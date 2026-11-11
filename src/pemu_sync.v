/*
 * Copyright (c) 2026 The PEMU team
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

// Two-flop synchronizer for asynchronous input pins.
module pemu_sync #(
    parameter WIDTH = 16
) (
    input  wire             clk,
    input  wire             rst_n,
    input  wire [WIDTH-1:0] d,
    output reg  [WIDTH-1:0] q
);

  reg [WIDTH-1:0] meta;

  always @(posedge clk) begin
    if (!rst_n) begin
      meta <= {WIDTH{1'b0}};
      q    <= {WIDTH{1'b0}};
    end else begin
      meta <= d;
`ifdef BUG_SYNC_ONE_STAGE
      q    <= d;                        // planted bug: only one flop, metastability can reach the logic
`else
      q    <= meta;
`endif
    end
  end

endmodule
