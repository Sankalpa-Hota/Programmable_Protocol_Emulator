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
 1049451     input  wire        clk,
~000006     input  wire        rst_n,
 065236     input  wire        sck,
 001097     input  wire        csn,
 009646     input  wire        mosi,
 003417     output wire        miso,
        
            // register bus
 000448     output wire        reg_we,
 001133     output wire [7:0]  reg_addr,
 009646     output wire [15:0] reg_wdata,
 001059     input  wire [15:0] reg_rdata,
        
            // program memory
 000510     output wire        imem_we,
 001133     output wire [7:0]  imem_addr,      // [7:6] engine, [5:0] word
 000602     output wire        imem_re,        // read request; data arrives on imem_rdata one clock later
 009646     output wire [15:0] imem_wdata,
 000042     input  wire [15:0] imem_rdata,
        
            // FIFOs
 000093     output wire [3:0]  tx_push,
 009646     output wire [15:0] tx_wdata,
 000027     input  wire [3:0]  tx_full,
 000061     output wire [3:0]  rx_pop,
 000026     input  wire [63:0] rx_rdata,
 000023     input  wire [3:0]  rx_empty,
        
 000686     output reg         err_set
        );
        
          localparam C_WREG = 4'h1;
          localparam C_RREG = 4'h2;
          localparam C_PUSH = 4'h3;
          localparam C_POP  = 4'h4;
          localparam C_WMEM = 4'h5;
          localparam C_RMEM = 4'h6;
        
 065236   reg       sck_q;
 032625   reg [2:0] bitcnt;
 009646   reg [6:0] shin;
 001089   reg [1:0] st;          // 0: command byte, 1: first byte after it, 2: data bytes
 003140   reg       ph;          // which half of a 16-bit word comes next
~000279   reg [7:0] cmd;
 001133   reg [7:0] addr;
 000810   reg [7:0] hold;
 003417   reg [7:0] out_sh;
 002076   reg       ld;          // load the next 16-bit read word in this cycle
 000602   reg       ld2;         // program memory reads: the synchronous memory answers one clock later
 000754   reg       pend_pop;    // a POP word is loaded but not yet consumed by the host
 000075   reg       pend_empty;  // ... and the FIFO was empty when it was loaded
        
 001097   wire active = !csn;
 065236   wire rise   = active && sck && !sck_q;
 065236   wire fall   = active && !sck && sck_q;
 008145   wire bc     = rise && (bitcnt == 3'd7);     // byte complete
 009646   wire [7:0] b = {shin, mosi};
        
 000279   wire [3:0] c   = cmd[7:4];
 000161   wire [1:0] eng = cmd[1:0];
          wire       _unused = &{cmd[3:2], 1'b0};
        
 1029716   assign miso       = active ? out_sh[7] : 1'b0;
          assign reg_addr   = addr;
          assign reg_wdata  = {hold, b};
          assign imem_addr  = addr;
          assign imem_wdata = {hold, b};
          assign tx_wdata   = {hold, b};
        
          // word to send for read commands
 000439   reg [15:0] rd_word;
 000134   reg        rd_empty;
 1049457   always @* begin
 1049457     rd_word  = 16'd0;
 1049457     rd_empty = 1'b0;
 1049457     case (c)
 189124       C_RREG: rd_word = reg_rdata;
 164132       C_POP: begin
 164132         rd_empty = rx_empty[eng];
 164132         rd_word  = rd_empty ? 16'd0 : rx_rdata[eng*16 +: 16];
              end
 696201       default: rd_word = 16'd0;
            endcase
          end
        
          // write strobes are combinational: they fire on the clock that completes
          // the low byte of a word, while {hold, b} and addr are still valid
 003132   wire wr_word = bc && (st == 2'd2) && ph;
          assign reg_we  = wr_word && (c == C_WREG);
          assign imem_re = ld && (c == C_RMEM);
          assign imem_we = wr_word && (c == C_WMEM);
 1049177   assign tx_push = (wr_word && (c == C_PUSH) && !tx_full[eng]) ? (4'd1 << eng) : 4'd0;
          // POP words are only peeked when loaded; the FIFO entry is consumed when the host
          // clocks the first bit of that word (first SCK rise of the byte). A frame that ends
          // early therefore never loses a word.
 000576   wire commit = rise && (bitcnt == 3'd0) && pend_pop;
        `ifdef BUG_SPI_POP_ON_LOAD
          assign rx_pop  = (ld && (c == C_POP) && !rd_empty) ? (4'd1 << eng) : 4'd0;   // planted bug: the old prefetch-pop
        `else
 1049237   assign rx_pop  = (commit && !pend_empty) ? (4'd1 << eng) : 4'd0;
        `endif
        
 1049451   always @(posedge clk) begin
 1049451     err_set <= 1'b0;
 1049421     if (!rst_n) begin
 000030       sck_q  <= 1'b0;
 000030       bitcnt <= 3'd0;
 000030       shin   <= 7'd0;
 000030       st     <= 2'd0;
 000030       ph     <= 1'b0;
 000030       cmd    <= 8'd0;
 000030       addr   <= 8'd0;
 000030       hold   <= 8'd0;
 000030       out_sh <= 8'd0;
 000030       ld     <= 1'b0;
 000030       ld2    <= 1'b0;
 000030       pend_pop   <= 1'b0;
 000030       pend_empty <= 1'b0;
 1049421     end else begin
 1049421       sck_q <= sck;
 1049421       ld    <= 1'b0;
 1049421       ld2   <= ld && (c == C_RMEM);
 1029686       if (!active) begin
        `ifndef BUG_SPI_CS_NORESET
 019735         bitcnt <= 3'd0;
        `endif
 019735         st     <= 2'd0;
 019735         ph     <= 1'b0;
 019735         out_sh <= 8'd0;
 019735         pend_pop <= 1'b0;
 1029686       end else begin
 1029084         if (ld2) begin
 000602           out_sh <= imem_rdata[15:8];
 000602           hold   <= imem_rdata[7:0];
                end
 1028212         if (ld && (c != C_RMEM)) begin
 001474           out_sh <= rd_word[15:8];
 001474           hold   <= rd_word[7:0];
 000754           if (c == C_POP) begin
 000754             pend_pop   <= 1'b1;
 000754             pend_empty <= rd_empty;
                  end
                end
 1029110         if (commit) begin
 000576           pend_pop <= 1'b0;
 000356           if (pend_empty) err_set <= 1'b1;
                end
        
        `ifdef BUG_SPI_SHIFT_EVERY_FALL
                if (fall) begin                                       // planted bug: also shifts after the last bit
        `else
 972595         if (fall && bitcnt != 3'd0) begin
        `endif
 057091           out_sh <= {out_sh[6:0], 1'b0};
                end
        
 964450         if (rise) begin
 065236           shin   <= {shin[5:0], mosi};
 065236           bitcnt <= bitcnt + 3'd1;
                end
        
 1021541         if (bc) begin
 008145           case (st)
 001089             2'd0: begin
 001089               cmd    <= b;
 001089               st     <= 2'd1;
 001089               ph     <= 1'b0;
 001089               out_sh <= 8'd0;
 000911               if (b[7:4] == C_POP) ld <= 1'b1;
                    end
 001078             2'd1: begin
 001078               st <= 2'd2;
 001078               case (c)
 000342                 C_WREG, C_WMEM: begin addr <= b; ph <= 1'b0; end
 000334                 C_RREG, C_RMEM: begin addr <= b; ph <= 1'b0; ld <= 1'b1; end
 000188                 C_PUSH:         begin hold <= b; ph <= 1'b1; end
 000178                 C_POP:          begin out_sh <= hold; ph <= 1'b1; end
 000036                 default: ;
                      endcase
                    end
 005978             default: begin
 005978               case (c)
 001924                 C_WREG, C_WMEM: begin
 000966                   if (!ph) begin
 000966                     hold <= b;
 000966                     ph   <= 1'b1;
 000958                   end else begin
        `ifndef BUG_SPI_NO_AUTOINC
 000958                     addr <= addr + 8'd1;
        `endif
 000958                     ph   <= 1'b0;
                          end
                        end
 001976                 C_RREG, C_RMEM: begin
 000988                   if (!ph) begin
 000988                     out_sh <= hold;
 000988                     ph     <= 1'b1;
 000988                   end else begin
 000988                     addr <= addr + 8'd1;
 000988                     ld   <= 1'b1;
 000988                     ph   <= 1'b0;
                          end
                        end
 001032                 C_PUSH: begin
 000610                   if (!ph) begin
 000422                     hold <= b;
 000422                     ph   <= 1'b1;
 000610                   end else begin
 000330                     if (tx_full[eng]) err_set <= 1'b1;
 000610                     ph <= 1'b0;
                          end
                        end
 000974                 C_POP: begin
 000576                   if (!ph) begin
 000398                     out_sh <= hold;
 000398                     ph     <= 1'b1;
 000576                   end else begin
 000576                     ld <= 1'b1;
 000576                     ph <= 1'b0;
                          end
                        end
 000072                 default: ;
                      endcase
                    end
                  endcase
                end
              end
            end
          end
        
        endmodule
        
