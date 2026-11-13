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
 1049451     input  wire             clk,
~000006     input  wire             rst_n,
 065236     input  wire [WIDTH-1:0] d,
 065236     output reg  [WIDTH-1:0] q
        );
        
 065236   reg [WIDTH-1:0] meta;
        
 1049451   always @(posedge clk) begin
 1049421     if (!rst_n) begin
 000030       meta <= {WIDTH{1'b0}};
 000030       q    <= {WIDTH{1'b0}};
 1049421     end else begin
 1049421       meta <= d;
        `ifdef BUG_SYNC_ONE_STAGE
              q    <= d;                        // planted bug: only one flop, metastability can reach the logic
        `else
 1049421       q    <= meta;
        `endif
            end
          end
        
        endmodule
        
