//      // verilator_coverage annotation
        /*
         * Copyright (c) 2026 The PEMU team
         * SPDX-License-Identifier: Apache-2.0
         */
        
        `default_nettype none
        
        // Two-flop synchronizer for asynchronous input pins.
        module pemu_sync #(
            parameter WIDTH = 16
        ) (
 012122     input  wire             clk,
~000003     input  wire             rst_n,
 000472     input  wire [WIDTH-1:0] d,
 000469     output reg  [WIDTH-1:0] q
        );
        
 000469   reg [WIDTH-1:0] meta;
        
 012122   always @(posedge clk) begin
 012107     if (!rst_n) begin
 000015       meta <= {WIDTH{1'b0}};
 000015       q    <= {WIDTH{1'b0}};
 012107     end else begin
 012107       meta <= d;
        `ifdef BUG_SYNC_ONE_STAGE
              q    <= d;                        // planted bug: only one flop, metastability can reach the logic
        `else
 012107       q    <= meta;
        `endif
            end
          end
        
        endmodule
        
