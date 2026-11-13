//      // verilator_coverage annotation
        /*
         * Copyright (c) 2026 The PEMU team
         * SPDX-License-Identifier: Apache-2.0
         */
        
        `default_nettype none
        
        // SPI target (mode 0, MSB first) used by the host to load programs, write
        // registers and move FIFO data. Inputs must already be synchronized.
        // SCK must be at most clk / 8.
        //
        // Commands (byte 0, low nibble = argument):
        //   0x1_ WRITE_REG  addr, {hi, lo}...       0x2_ READ_REG  addr, {hi, lo}...
        //   0x3e PUSH       {hi, lo}... to engine e 0x4e POP       {hi, lo}... from engine e
        //   0x5_ WRITE_IMEM addr, {hi, lo}...       0x6_ READ_IMEM addr, {hi, lo}...
        module pemu_host_spi (
 710282     input  wire        clk,
~000020     input  wire        rst_n,
 044656     input  wire        sck,
 000926     input  wire        csn,
 003786     input  wire        mosi,
 001547     output wire        miso,
        
            // register bus
 000461     output wire        reg_we,
 001119     output wire [7:0]  reg_addr,
 003786     output wire [15:0] reg_wdata,
 000514     input  wire [15:0] reg_rdata,
        
            // program memory
 000526     output wire        imem_we,
 001119     output wire [7:0]  imem_addr,      // [7:6] engine, [5:0] word
 000312     output wire        imem_re,        // read request; data arrives on imem_rdata one clock later
 003786     output wire [15:0] imem_wdata,
 001505     input  wire [15:0] imem_rdata,
        
            // FIFOs
~000095     output wire [3:0]  tx_push,
 003786     output wire [15:0] tx_wdata,
~000012     input  wire [3:0]  tx_full,
~000085     output wire [3:0]  rx_pop,
~000028     input  wire [63:0] rx_rdata,
~000071     input  wire [3:0]  rx_empty,
        
%000000     output reg         err_set
        );
        
          localparam C_WREG = 4'h1;
          localparam C_RREG = 4'h2;
          localparam C_PUSH = 4'h3;
          localparam C_POP  = 4'h4;
          localparam C_WMEM = 4'h5;
          localparam C_RMEM = 4'h6;
        
 044656   reg       sck_q;
 022328   reg [2:0] bitcnt;
 003786   reg [6:0] shin;
 000906   reg [1:0] st;          // 0: command byte, 1: first byte after it, 2: data bytes
 002000   reg       ph;          // which half of a 16-bit word comes next
~000153   reg [7:0] cmd;
 001119   reg [7:0] addr;
 000640   reg [7:0] hold;
 002035   reg [7:0] out_sh;
 001476   reg       ld;          // load the next 16-bit read word in this cycle
 000312   reg       ld2;         // program memory reads: the synchronous memory answers one clock later
 000234   reg       pend_pop;    // a POP word is loaded but not yet consumed by the host
 000063   reg       pend_empty;  // ... and the FIFO was empty when it was loaded
        
 000926   wire active = !csn;
 044656   wire rise   = active && sck && !sck_q;
 044656   wire fall   = active && !sck && sck_q;
 005582   wire bc     = rise && (bitcnt == 3'd7);     // byte complete
 003786   wire [7:0] b = {shin, mosi};
        
~000153   wire [3:0] c   = cmd[7:4];
 000033   wire [1:0] eng = cmd[1:0];
          wire       _unused = &{cmd[3:2], 1'b0};
        
 364636   assign miso       = active ? out_sh[7] : 1'b0;
          assign reg_addr   = addr;
          assign reg_wdata  = {hold, b};
          assign imem_addr  = addr;
          assign imem_wdata = {hold, b};
          assign tx_wdata   = {hold, b};
        
          // word to send for read commands
 000647   reg [15:0] rd_word;
 000064   reg        rd_empty;
 710302   always @* begin
 710302     rd_word  = 16'd0;
 710302     rd_empty = 1'b0;
 710302     case (c)
 155771       C_RREG: rd_word = reg_rdata;
 027439       C_POP: begin
 027439         rd_empty = rx_empty[eng];
 027439         rd_word  = rd_empty ? 16'd0 : rx_rdata[eng*16 +: 16];
              end
 527092       default: rd_word = 16'd0;
            endcase
          end
        
          // write strobes are combinational: they fire on the clock that completes
          // the low byte of a word, while {hold, b} and addr are still valid
 002000   wire wr_word = bc && (st == 2'd2) && ph;
          assign reg_we  = wr_word && (c == C_WREG);
          assign imem_re = ld && (c == C_RMEM);
          assign imem_we = wr_word && (c == C_WMEM);
 710179   assign tx_push = (wr_word && (c == C_PUSH) && !tx_full[eng]) ? (4'd1 << eng) : 4'd0;
          // POP words are only peeked when loaded; the FIFO entry is consumed when the host
          // clocks the first bit of that word (first SCK rise of the byte). A frame that ends
          // early therefore never loses a word.
 000121   wire commit = rise && (bitcnt == 3'd0) && pend_pop;
        `ifdef BUG_SPI_POP_ON_LOAD
          assign rx_pop  = (ld && (c == C_POP) && !rd_empty) ? (4'd1 << eng) : 4'd0;   // planted bug: the old prefetch-pop
        `else
 710181   assign rx_pop  = (commit && !pend_empty) ? (4'd1 << eng) : 4'd0;
        `endif
        
 710282   always @(posedge clk) begin
 710282     err_set <= 1'b0;
 710182     if (!rst_n) begin
 000100       sck_q  <= 1'b0;
 000100       bitcnt <= 3'd0;
 000100       shin   <= 7'd0;
 000100       st     <= 2'd0;
 000100       ph     <= 1'b0;
 000100       cmd    <= 8'd0;
 000100       addr   <= 8'd0;
 000100       hold   <= 8'd0;
 000100       out_sh <= 8'd0;
 000100       ld     <= 1'b0;
 000100       ld2    <= 1'b0;
 000100       pend_pop   <= 1'b0;
 000100       pend_empty <= 1'b0;
 710182     end else begin
 710182       sck_q <= sck;
 710182       ld    <= 1'b0;
 710182       ld2   <= ld && (c == C_RMEM);
 364536       if (!active) begin
        `ifndef BUG_SPI_CS_NORESET
 345646         bitcnt <= 3'd0;
        `endif
 345646         st     <= 2'd0;
 345646         ph     <= 1'b0;
 345646         out_sh <= 8'd0;
 345646         pend_pop <= 1'b0;
 364536       end else begin
 364224         if (ld2) begin
 000312           out_sh <= imem_rdata[15:8];
 000312           hold   <= imem_rdata[7:0];
                end
 363372         if (ld && (c != C_RMEM)) begin
 001164           out_sh <= rd_word[15:8];
 001164           hold   <= rd_word[7:0];
 000930           if (c == C_POP) begin
 000234             pend_pop   <= 1'b1;
 000234             pend_empty <= rd_empty;
                  end
                end
 364415         if (commit) begin
 000121           pend_pop <= 1'b0;
~000121           if (pend_empty) err_set <= 1'b1;
                end
        
        `ifdef BUG_SPI_SHIFT_EVERY_FALL
                if (fall) begin                                       // planted bug: also shifts after the last bit
        `else
 325462         if (fall && bitcnt != 3'd0) begin
        `endif
 039074           out_sh <= {out_sh[6:0], 1'b0};
                end
        
 319880         if (rise) begin
 044656           shin   <= {shin[5:0], mosi};
 044656           bitcnt <= bitcnt + 3'd1;
                end
        
 358954         if (bc) begin
 005582           case (st)
 000906             2'd0: begin
 000906               cmd    <= b;
 000906               st     <= 2'd1;
 000906               ph     <= 1'b0;
 000906               out_sh <= 8'd0;
 000793               if (b[7:4] == C_POP) ld <= 1'b1;
                    end
 000906             2'd1: begin
 000906               st <= 2'd2;
 000906               case (c)
 000203                 C_WREG, C_WMEM: begin addr <= b; ph <= 1'b0; end
 000473                 C_RREG, C_RMEM: begin addr <= b; ph <= 1'b0; ld <= 1'b1; end
 000117                 C_PUSH:         begin hold <= b; ph <= 1'b1; end
 000113                 C_POP:          begin out_sh <= hold; ph <= 1'b1; end
%000000                 default: ;
                      endcase
                    end
 003770             default: begin
 003770               case (c)
 001974                 C_WREG, C_WMEM: begin
 000987                   if (!ph) begin
 000987                     hold <= b;
 000987                     ph   <= 1'b1;
 000987                   end else begin
        `ifndef BUG_SPI_NO_AUTOINC
 000987                     addr <= addr + 8'd1;
        `endif
 000987                     ph   <= 1'b0;
                          end
                        end
 001538                 C_RREG, C_RMEM: begin
 000769                   if (!ph) begin
 000769                     out_sh <= hold;
 000769                     ph     <= 1'b1;
 000769                   end else begin
 000769                     addr <= addr + 8'd1;
 000769                     ld   <= 1'b1;
 000769                     ph   <= 1'b0;
                          end
                        end
 000129                 C_PUSH: begin
 000123                   if (!ph) begin
 000006                     hold <= b;
 000006                     ph   <= 1'b1;
 000123                   end else begin
~000123                     if (tx_full[eng]) err_set <= 1'b1;
 000123                     ph <= 1'b0;
                          end
                        end
 000129                 C_POP: begin
 000121                   if (!ph) begin
 000008                     out_sh <= hold;
 000008                     ph     <= 1'b1;
 000121                   end else begin
 000121                     ld <= 1'b1;
 000121                     ph <= 1'b0;
                          end
                        end
%000000                 default: ;
                      endcase
                    end
                  endcase
                end
              end
            end
          end
        
        endmodule
        
