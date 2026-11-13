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
 886687     input  wire             clk,
~000027     input  wire             rst_n,
 108464     input  wire [WIDTH-1:0] d,
 108464     output reg  [WIDTH-1:0] q
        );
        
 108464   reg [WIDTH-1:0] meta;
        
 886687   always @(posedge clk) begin
 886552     if (!rst_n) begin
 000135       meta <= {WIDTH{1'b0}};
 000135       q    <= {WIDTH{1'b0}};
 886552     end else begin
 886552       meta <= d;
        `ifdef BUG_SYNC_ONE_STAGE
              q    <= d;                        // planted bug: only one flop, metastability can reach the logic
        `else
 886552       q    <= meta;
        `endif
            end
          end
        
        endmodule
        
