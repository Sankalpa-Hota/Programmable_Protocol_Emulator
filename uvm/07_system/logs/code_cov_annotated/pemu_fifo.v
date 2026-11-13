//      // verilator_coverage annotation
        /*
         * Copyright (c) 2026 The PEMU team
         * SPDX-License-Identifier: Apache-2.0
         */
        
        `default_nettype none
        
        // 4-entry, 16-bit synchronous FIFO. Push and pop may happen in the same cycle.
        // The head entry is always visible on dout.
        module pemu_fifo (
 5682256     input  wire        clk,
~000160     input  wire        rst_n,
 000058     input  wire        clear,
 000244     input  wire        push,
 015192     input  wire [15:0] din,
 000244     input  wire        pop,
 000082     output wire [15:0] dout,
 000020     output wire        full,
 000314     output wire        empty
        );
        
 000130   reg [1:0]  rd_ptr;
 000130   reg [1:0]  wr_ptr;
 000244   reg [2:0]  count;
        
        `ifdef BUG_FIFO_PUSH_FULL
          wire do_push = push;                  // planted bug: writes over the oldest entry when full
        `else
 000244   wire do_push = push && !full;
        `endif
 000244   wire do_pop  = pop && !empty;
        
          assign full  = (count == 3'd4);
          assign empty = (count == 3'd0);
 000023   wire [15:0] word0, word1, word2, word3;
 5292747   assign dout  = (rd_ptr == 2'd0) ? word0 : (rd_ptr == 2'd1) ? word1 : (rd_ptr == 2'd2) ? word2 : word3;
        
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
 000072       wire en_w = do_push && !clear && (wr_ptr == gw);
 000072       wire gclk_w;
              pemu_cg u_cg (.clk(clk), .en(en_w), .gclk(gclk_w));
 000023       reg [15:0] word;                  // one register per word, each on its own gated clock
~000244       always @(posedge gclk_w) if (`PEMU_CG_ON(en_w)) word <= din;
            end
          endgenerate
          assign word0 = g_word[0].word;
          assign word1 = g_word[1].word;
          assign word2 = g_word[2].word;
          assign word3 = g_word[3].word;
        `undef PEMU_CG_ON
        
 5682256   always @(posedge clk) begin
 000800     if (!rst_n) begin
 000800       rd_ptr <= 2'd0;
 000800       wr_ptr <= 2'd0;
 000800       count  <= 3'd0;
 5681398     end else if (clear) begin
 000058       rd_ptr <= 2'd0;
 000058       wr_ptr <= 2'd0;
 000058       count  <= 3'd0;
 5681398     end else begin
 5681154       if (do_push) begin
 000244         wr_ptr      <= wr_ptr + 2'd1;
              end
 5681154       if (do_pop) begin
 000244         rd_ptr <= rd_ptr + 2'd1;
              end
        `ifdef BUG_FIFO_COUNT
              if (do_push) begin                // planted bug: a simultaneous push and pop is counted as a push
        `else
 000244       if (do_push && !do_pop) begin
        `endif
 000244         count <= count + 3'd1;
 5680910       end else if (do_pop && !do_push) begin
 000244         count <= count - 3'd1;
              end
            end
          end
        
        endmodule
        
