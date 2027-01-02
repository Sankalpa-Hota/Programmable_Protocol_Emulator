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
 18354520     input  wire        clk,
~000288     input  wire        rst_n,
 000110     input  wire        clear,
 000831     input  wire        push,
 050631     input  wire [15:0] din,
 000831     input  wire        pop,
 000274     output wire [15:0] dout,
 000154     output wire        full,
 000798     output wire        empty,
~000831     output wire [3:0]  level     // words in the FIFO (15 also stands for 16)
        );
        
          localparam AW = (DEPTH <= 2) ? 1 : (DEPTH <= 4) ? 2 : (DEPTH <= 8) ? 3 : 4;
 000430   reg [AW-1:0] rd_ptr;
 000430   reg [AW-1:0] wr_ptr;
 000831   reg [AW:0]   count;
        
        `ifdef BUG_FIFO_PUSH_FULL
          wire do_push = push;                  // planted bug: writes over the oldest entry when full
        `else
 000831   wire do_push = push && !full;
        `endif
 000831   wire do_pop  = pop && !empty;
        
          assign full  = (count == DEPTH[AW:0]);
~000831   wire [4:0] count5 = {{(4-AW){1'b0}}, count};
~18354808   assign level = count5[4] ? 4'd15 : count5[3:0];
          assign empty = (count == {(AW+1){1'b0}});
 000061   wire [15:0] words [0:DEPTH-1];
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
 000226       wire en_w = do_push && !clear && (wr_ptr == gw);
 000226       wire gclk_w;
              pemu_cg u_cg (.clk(clk), .en(en_w), .gclk(gclk_w));
 000061       reg [15:0] word;                  // one register per word, each on its own gated clock
~000831       always @(posedge gclk_w) if (`PEMU_CG_ON(en_w)) word <= din;
              assign words[gw] = word;
            end
          endgenerate
        `undef PEMU_CG_ON
        
 18354520   always @(posedge clk) begin
 001440     if (!rst_n) begin
 001440       rd_ptr <= {AW{1'b0}};
 001440       wr_ptr <= {AW{1'b0}};
 001440       count  <= {(AW+1){1'b0}};
 18352970     end else if (clear) begin
 000110       rd_ptr <= {AW{1'b0}};
 000110       wr_ptr <= {AW{1'b0}};
 000110       count  <= {(AW+1){1'b0}};
 18352970     end else begin
 18352139       if (do_push) begin
 000831         wr_ptr      <= wr_ptr + 1'b1;
              end
 18352139       if (do_pop) begin
 000831         rd_ptr <= rd_ptr + 1'b1;
              end
        `ifdef BUG_FIFO_COUNT
              if (do_push) begin                // planted bug: a simultaneous push and pop is counted as a push
        `else
 000831       if (do_push && !do_pop) begin
        `endif
 000831         count <= count + 1'b1;
 18351308       end else if (do_pop && !do_push) begin
 000831         count <= count - 1'b1;
              end
            end
          end
        
        endmodule
        
