//      // verilator_coverage annotation
        /*
         * Copyright (c) 2026 The PEMU team
         * SPDX-License-Identifier: Apache-2.0
         */
        
        `default_nettype none
        
        // DEPTH-entry, 16-bit synchronous FIFO (DEPTH a power of two, 2 to 16; 4 in the tape-out build).
        // Push and pop may happen in the same cycle. The head entry is always visible on dout.
        module pemu_fifo #(
            parameter DEPTH = 4
        ) (
 7093496     input  wire        clk,
~000216     input  wire        rst_n,
 000156     input  wire        clear,
 000227     input  wire        push,
 069987     input  wire [15:0] din,
 000093     input  wire        pop,
 000064     output wire [15:0] dout,
 000029     output wire        full,
 000322     output wire        empty
        );
        
          localparam AW = (DEPTH <= 2) ? 1 : (DEPTH <= 4) ? 2 : (DEPTH <= 8) ? 3 : 4;
 000063   reg [AW-1:0] rd_ptr;
 000133   reg [AW-1:0] wr_ptr;
 000170   reg [AW:0]   count;
        
        `ifdef BUG_FIFO_PUSH_FULL
          wire do_push = push;                  // planted bug: writes over the oldest entry when full
        `else
 000227   wire do_push = push && !full;
        `endif
 000093   wire do_pop  = pop && !empty;
        
          assign full  = (count == DEPTH[AW:0]);
          assign empty = (count == {(AW+1){1'b0}});
~000031   wire [15:0] words [0:DEPTH-1];
          assign dout  = words[rd_ptr];
        
          // Each 16-bit word has its own clock gate: clocked only when it is written.
        `ifdef CG_AS_ENABLE
          `define PEMU_CG_ON(e) (e)
        `else
          `define PEMU_CG_ON(e) 1'b1
        `endif
          genvar gw;
          generate
            for (gw = 0; gw < DEPTH; gw = gw + 1) begin : g_word
              // no reset: a word is read only after a push has written it (an empty FIFO's output is never
              // used: the host reads 0, a pull waits), so the gate opens only on a push
 000091       wire en_w = do_push && !clear && (wr_ptr == gw);
 000091       wire gclk_w;
              pemu_cg u_cg (.clk(clk), .en(en_w), .gclk(gclk_w));
~000031       reg [15:0] word;                  // one register per word, each on its own gated clock
~000227       always @(posedge gclk_w) if (`PEMU_CG_ON(en_w)) word <= din;
              assign words[gw] = word;
            end
          endgenerate
        `undef PEMU_CG_ON
        
 7093496   always @(posedge clk) begin
 001080     if (!rst_n) begin
 001080       rd_ptr <= {AW{1'b0}};
 001080       wr_ptr <= {AW{1'b0}};
 001080       count  <= {(AW+1){1'b0}};
 7092260     end else if (clear) begin
 000156       rd_ptr <= {AW{1'b0}};
 000156       wr_ptr <= {AW{1'b0}};
 000156       count  <= {(AW+1){1'b0}};
 7092260     end else begin
 7092033       if (do_push) begin
 000227         wr_ptr      <= wr_ptr + 1'b1;
              end
 7092167       if (do_pop) begin
 000093         rd_ptr <= rd_ptr + 1'b1;
              end
        `ifdef BUG_FIFO_COUNT
              if (do_push) begin                // planted bug: a simultaneous push and pop is counted as a push
        `else
 000227       if (do_push && !do_pop) begin
        `endif
 000227         count <= count + 1'b1;
 7091940       end else if (do_pop && !do_push) begin
 000093         count <= count - 1'b1;
              end
            end
          end
        
        endmodule
        
