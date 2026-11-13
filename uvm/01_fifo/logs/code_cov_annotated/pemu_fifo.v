//      // verilator_coverage annotation
        /*
         * Copyright (c) 2026 The PEMU team
         * SPDX-License-Identifier: Apache-2.0
         */
        
        `default_nettype none
        
        // 4-entry, 16-bit synchronous FIFO. Push and pop may happen in the same cycle.
        // The head entry is always visible on dout.
        module pemu_fifo (
 007764     input  wire        clk,
~000006     input  wire        rst_n,
 001802     input  wire        clear,
 001816     input  wire        push,
 001949     input  wire [15:0] din,
 001824     input  wire        pop,
 000748     output wire [15:0] dout,
 000033     output wire        full,
 001481     output wire        empty
        );
        
 000636   reg [1:0]  rd_ptr;
 001652   reg [1:0]  wr_ptr;
 001682   reg [2:0]  count;
        
        `ifdef BUG_FIFO_PUSH_FULL
          wire do_push = push;                  // planted bug: writes over the oldest entry when full
        `else
 001837   wire do_push = push && !full;
        `endif
 001371   wire do_pop  = pop && !empty;
        
          assign full  = (count == 3'd4);
          assign empty = (count == 3'd0);
 000376   wire [15:0] word0, word1, word2, word3;
 006372   assign dout  = (rd_ptr == 2'd0) ? word0 : (rd_ptr == 2'd1) ? word1 : (rd_ptr == 2'd2) ? word2 : word3;
        
          // Each 16-bit word has its own clock gate: clocked only when it is written.
        `ifdef CG_AS_ENABLE
          `define PEMU_CG_ON(e) (e)
        `else
          `define PEMU_CG_ON(e) 1'b1
        `endif
          genvar gw;
          generate
            for (gw = 0; gw < 4; gw = gw + 1) begin : g_word
              // no reset: a word is read only after a push has written it (an empty FIFO's output is never
              // used: the host reads 0, a pull waits), so the gate opens only on a push
 001552       wire en_w = do_push && !clear && (wr_ptr == gw);
 001406       wire gclk_w;
              pemu_cg u_cg (.clk(clk), .en(en_w), .gclk(gclk_w));
 000376       reg [15:0] word;                  // one register per word, each on its own gated clock
~002376       always @(posedge gclk_w) if (`PEMU_CG_ON(en_w)) word <= din;
            end
          endgenerate
          assign word0 = g_word[0].word;
          assign word1 = g_word[1].word;
          assign word2 = g_word[2].word;
          assign word3 = g_word[3].word;
        `undef PEMU_CG_ON
        
 007764   always @(posedge clk) begin
 000030     if (!rst_n) begin
 000030       rd_ptr <= 2'd0;
 000030       wr_ptr <= 2'd0;
 000030       count  <= 3'd0;
 004593     end else if (clear) begin
 003141       rd_ptr <= 2'd0;
 003141       wr_ptr <= 2'd0;
 003141       count  <= 3'd0;
 004593     end else begin
 002376       if (do_push) begin
 002376         wr_ptr      <= wr_ptr + 2'd1;
              end
 003735       if (do_pop) begin
 000858         rd_ptr <= rd_ptr + 2'd1;
              end
        `ifdef BUG_FIFO_COUNT
              if (do_push) begin                // planted bug: a simultaneous push and pop is counted as a push
        `else
 001959       if (do_push && !do_pop) begin
        `endif
 001959         count <= count + 3'd1;
 002193       end else if (do_pop && !do_push) begin
 000441         count <= count - 3'd1;
              end
            end
          end
        
        endmodule
        
