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
 317210     input  wire        clk,
~000164     input  wire        rst_n,
 001028     input  wire        clear,
 013950     input  wire        push,
 010377     input  wire [15:0] din,
 013766     input  wire        pop,
 000895     output wire [15:0] dout,
 000976     output wire        full,
 001958     output wire        empty
        );
        
          localparam AW = (DEPTH <= 2) ? 1 : (DEPTH <= 4) ? 2 : (DEPTH <= 8) ? 3 : 4;
 001248   reg [AW-1:0] rd_ptr;
 002011   reg [AW-1:0] wr_ptr;
 002981   reg [AW:0]   count;
        
        `ifdef BUG_FIFO_PUSH_FULL
          wire do_push = push;                  // planted bug: writes over the oldest entry when full
        `else
 003486   wire do_push = push && !full;
        `endif
 002310   wire do_pop  = pop && !empty;
        
          assign full  = (count == DEPTH[AW:0]);
          assign empty = (count == {(AW+1){1'b0}});
 000285   wire [15:0] words [0:DEPTH-1];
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
 001363       wire en_w = do_push && !clear && (wr_ptr == gw);
 001192       wire gclk_w;
              pemu_cg u_cg (.clk(clk), .en(en_w), .gclk(gclk_w));
 000285       reg [15:0] word;                  // one register per word, each on its own gated clock
~003770       always @(posedge gclk_w) if (`PEMU_CG_ON(en_w)) word <= din;
              assign words[gw] = word;
            end
          endgenerate
        `undef PEMU_CG_ON
        
 317210   always @(posedge clk) begin
 000820     if (!rst_n) begin
 000820       rd_ptr <= {AW{1'b0}};
 000820       wr_ptr <= {AW{1'b0}};
 000820       count  <= {(AW+1){1'b0}};
 315360     end else if (clear) begin
 001030       rd_ptr <= {AW{1'b0}};
 001030       wr_ptr <= {AW{1'b0}};
 001030       count  <= {(AW+1){1'b0}};
 315360     end else begin
 311590       if (do_push) begin
 003770         wr_ptr      <= wr_ptr + 1'b1;
              end
 313113       if (do_pop) begin
 002247         rd_ptr <= rd_ptr + 1'b1;
              end
        `ifdef BUG_FIFO_COUNT
              if (do_push) begin                // planted bug: a simultaneous push and pop is counted as a push
        `else
 003714       if (do_push && !do_pop) begin
        `endif
 003714         count <= count + 1'b1;
 309455       end else if (do_pop && !do_push) begin
 002191         count <= count - 1'b1;
              end
            end
          end
        
        endmodule
        
