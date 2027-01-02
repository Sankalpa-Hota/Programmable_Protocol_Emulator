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
 2294315     input  wire             clk,
~000036     input  wire             rst_n,
~166888     input  wire [WIDTH-1:0] d,
~166888     output reg  [WIDTH-1:0] q
        );
        
~166888   reg [WIDTH-1:0] meta;
        
 2294315   always @(posedge clk) begin
 2294135     if (!rst_n) begin
 000180       meta <= {WIDTH{1'b0}};
 000180       q    <= {WIDTH{1'b0}};
 2294135     end else begin
 2294135       meta <= d;
        `ifdef BUG_SYNC_ONE_STAGE
              q    <= d;                        // planted bug: only one flop, metastability can reach the logic
        `else
 2294135       q    <= meta;
        `endif
            end
          end
        
        endmodule
        
