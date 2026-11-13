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
 710282     input  wire             clk,
~000020     input  wire             rst_n,
~044656     input  wire [WIDTH-1:0] d,
~044656     output reg  [WIDTH-1:0] q
        );
        
~044656   reg [WIDTH-1:0] meta;
        
 710282   always @(posedge clk) begin
 710182     if (!rst_n) begin
 000100       meta <= {WIDTH{1'b0}};
 000100       q    <= {WIDTH{1'b0}};
 710182     end else begin
 710182       meta <= d;
        `ifdef BUG_SYNC_ONE_STAGE
              q    <= d;                        // planted bug: only one flop, metastability can reach the logic
        `else
 710182       q    <= meta;
        `endif
            end
          end
        
        endmodule
        
