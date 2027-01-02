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
 2294315     input  wire        clk,
~000036     input  wire        rst_n,
 166888     input  wire        sck,
 004587     input  wire        csn,
 012602     input  wire        mosi,
 004381     output wire        miso,
        
            // register bus
 000832     output wire        reg_we,
 004436     output wire [7:0]  reg_addr,
 012602     output wire [15:0] reg_wdata,
 003465     input  wire [15:0] reg_rdata,
        
            // program memory
 000953     output wire        imem_we,
 004436     output wire [9:0]  imem_addr,      // [9:8] engine, [7:6] page, [5:0] word
 000312     output wire        imem_re,        // read request; data arrives on imem_rdata one clock later
 012602     output wire [15:0] imem_wdata,
 004247     input  wire [15:0] imem_rdata,
        
            // FIFOs
 000315     output wire [3:0]  tx_push,
 012602     output wire [15:0] tx_wdata,
~000015     input  wire [3:0]  tx_full,
~000344     output wire [3:0]  rx_pop,
~000113     input  wire [63:0] rx_rdata,
~000160     input  wire [3:0]  rx_empty,
        
%000000     output reg         err_set
        );
        
          localparam C_WREG = 4'h1;
          localparam C_RREG = 4'h2;
          localparam C_PUSH = 4'h3;
          localparam C_POP  = 4'h4;
          localparam C_WMEM = 4'h5;
          localparam C_RMEM = 4'h6;
        
 166888   reg       sck_q;
 083444   reg [2:0] bitcnt;
 012602   reg [6:0] shin;
 004551   reg [1:0] st;          // 0: command byte, 1: first byte after it, 2: data bytes
 006288   reg       ph;          // which half of a 16-bit word comes next
~000490   reg [7:0] cmd;
 004436   reg [7:0] addr;        // register address; for program memory {engine[1:0], word[5:0]}
 000113   reg [1:0] page;        // program memory: 64-word page, from bits 1:0 of the command
 003640   reg [7:0] hold;
 007794   reg [7:0] out_sh;
 007894   reg       ld;          // load the next 16-bit read word in this cycle
 000312   reg       ld2;         // program memory reads: the synchronous memory answers one clock later
 000846   reg       pend_pop;    // a POP word is loaded but not yet consumed by the host
 000170   reg       pend_empty;  // ... and the FIFO was empty when it was loaded
        
 004587   wire active = !csn;
 166888   wire rise   = active && sck && !sck_q;
 166888   wire fall   = active && !sck && sck_q;
 020861   wire bc     = rise && (bitcnt == 3'd7);     // byte complete
 012602   wire [7:0] b = {shin, mosi};
        
~000490   wire [3:0] c   = cmd[7:4];
 000111   wire [1:0] eng = cmd[1:0];
          wire       _unused = &{cmd[3:2], 1'b0};
        
 1371764   assign miso       = active ? out_sh[7] : 1'b0;
          assign reg_addr   = addr;
          assign reg_wdata  = {hold, b};
          assign imem_addr  = {addr[7:6], page, addr[5:0]};
          // the next address of a burst: program memory carries from the word into the page, then the engine
 000064   wire       is_mem = (c == C_WMEM) || (c == C_RMEM);
 004472   wire [9:0] imem_next = imem_addr + 10'd1;
          assign imem_wdata = {hold, b};
          assign tx_wdata   = {hold, b};
        
          // word to send for read commands
 004067   reg [15:0] rd_word;
 000174   reg        rd_empty;
 2294351   always @* begin
 2294351     rd_word  = 16'd0;
 2294351     rd_empty = 1'b0;
 2294351     case (c)
 1376621       C_RREG: rd_word = reg_rdata;
 155978       C_POP: begin
 155978         rd_empty = rx_empty[eng];
 155978         rd_word  = rd_empty ? 16'd0 : rx_rdata[eng*16 +: 16];
              end
 761752       default: rd_word = 16'd0;
            endcase
          end
        
          // write strobes are combinational: they fire on the clock that completes
          // the low byte of a word, while {hold, b} and addr are still valid
 006288   wire wr_word = bc && (st == 2'd2) && ph;
          assign reg_we  = wr_word && (c == C_WREG);
          assign imem_re = ld && (c == C_RMEM);
          assign imem_we = wr_word && (c == C_WMEM);
 2293947   assign tx_push = (wr_word && (c == C_PUSH) && !tx_full[eng]) ? (4'd1 << eng) : 4'd0;
          // POP words are only peeked when loaded; the FIFO entry is consumed when the host
          // clocks the first bit of that word (first SCK rise of the byte). A frame that ends
          // early therefore never loses a word.
 000427   wire commit = rise && (bitcnt == 3'd0) && pend_pop;
        `ifdef BUG_SPI_POP_ON_LOAD
          assign rx_pop  = (ld && (c == C_POP) && !rd_empty) ? (4'd1 << eng) : 4'd0;   // planted bug: the old prefetch-pop
        `else
 2293924   assign rx_pop  = (commit && !pend_empty) ? (4'd1 << eng) : 4'd0;
        `endif
        
 2294315   always @(posedge clk) begin
 2294315     err_set <= 1'b0;
 2294135     if (!rst_n) begin
 000180       sck_q  <= 1'b0;
 000180       bitcnt <= 3'd0;
 000180       shin   <= 7'd0;
 000180       st     <= 2'd0;
 000180       ph     <= 1'b0;
 000180       cmd    <= 8'd0;
 000180       addr   <= 8'd0;
 000180       page   <= 2'd0;
 000180       hold   <= 8'd0;
 000180       out_sh <= 8'd0;
 000180       ld     <= 1'b0;
 000180       ld2    <= 1'b0;
 000180       pend_pop   <= 1'b0;
 000180       pend_empty <= 1'b0;
 2294135     end else begin
 2294135       sck_q <= sck;
 2294135       ld    <= 1'b0;
 2294135       ld2   <= ld && (c == C_RMEM);
 1371584       if (!active) begin
        `ifndef BUG_SPI_CS_NORESET
 922551         bitcnt <= 3'd0;
        `endif
 922551         st     <= 2'd0;
 922551         ph     <= 1'b0;
 922551         out_sh <= 8'd0;
 922551         pend_pop <= 1'b0;
 1371584       end else begin
 1371272         if (ld2) begin
 000312           out_sh <= imem_rdata[15:8];
 000312           hold   <= imem_rdata[7:0];
                end
 1364002         if (ld && (c != C_RMEM)) begin
 007582           out_sh <= rd_word[15:8];
 007582           hold   <= rd_word[7:0];
 006736           if (c == C_POP) begin
 000846             pend_pop   <= 1'b1;
 000846             pend_empty <= rd_empty;
                  end
                end
 1371157         if (commit) begin
 000427           pend_pop <= 1'b0;
~000427           if (pend_empty) err_set <= 1'b1;
                end
        
        `ifdef BUG_SPI_SHIFT_EVERY_FALL
                if (fall) begin                                       // planted bug: also shifts after the last bit
        `else
 1225557         if (fall && bitcnt != 3'd0) begin
        `endif
 146027           out_sh <= {out_sh[6:0], 1'b0};
                end
        
 1204696         if (rise) begin
 166888           shin   <= {shin[5:0], mosi};
 166888           bitcnt <= bitcnt + 3'd1;
                end
        
 1350723         if (bc) begin
 020861           case (st)
 004551             2'd0: begin
 004551               cmd    <= b;
 004551               page   <= b[1:0];
 004551               st     <= 2'd1;
 004551               ph     <= 1'b0;
 004551               out_sh <= 8'd0;
 004132               if (b[7:4] == C_POP) ld <= 1'b1;
                    end
 004551             2'd1: begin
 004551               st <= 2'd2;
 004551               case (c)
 000358                 C_WREG, C_WMEM: begin addr <= b; ph <= 1'b0; end
 003376                 C_RREG, C_RMEM: begin addr <= b; ph <= 1'b0; ld <= 1'b1; end
 000398                 C_PUSH:         begin hold <= b; ph <= 1'b1; end
 000419                 C_POP:          begin out_sh <= hold; ph <= 1'b1; end
%000000                 default: ;
                      endcase
                    end
 011759             default: begin
 011759               case (c)
 003570                 C_WREG, C_WMEM: begin
 001785                   if (!ph) begin
 001785                     hold <= b;
 001785                     ph   <= 1'b1;
 001785                   end else begin
        `ifndef BUG_SPI_NO_AUTOINC
 001785                     addr <= is_mem ? {imem_next[9:8], imem_next[5:0]} : addr + 8'd1;
 001785                     page <= imem_next[7:6];
        `endif
 001785                     ph   <= 1'b0;
                          end
                        end
 007344                 C_RREG, C_RMEM: begin
 003672                   if (!ph) begin
 003672                     out_sh <= hold;
 003672                     ph     <= 1'b1;
 003672                   end else begin
 003672                     addr <= is_mem ? {imem_next[9:8], imem_next[5:0]} : addr + 8'd1;
 003672                     page <= imem_next[7:6];
 003672                     ld   <= 1'b1;
 003672                     ph   <= 1'b0;
                          end
                        end
 000410                 C_PUSH: begin
 000404                   if (!ph) begin
 000006                     hold <= b;
 000006                     ph   <= 1'b1;
 000404                   end else begin
~000404                     if (tx_full[eng]) err_set <= 1'b1;
 000404                     ph <= 1'b0;
                          end
                        end
 000435                 C_POP: begin
 000427                   if (!ph) begin
 000008                     out_sh <= hold;
 000008                     ph     <= 1'b1;
 000427                   end else begin
 000427                     ld <= 1'b1;
 000427                     ph <= 1'b0;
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
        
