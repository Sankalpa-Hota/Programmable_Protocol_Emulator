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
 886687     input  wire        clk,
~000027     input  wire        rst_n,
 108464     input  wire        sck,
 000825     input  wire        csn,
 017491     input  wire        mosi,
 003916     output wire        miso,
        
            // register bus
 001180     output wire        reg_we,
 003139     output wire [7:0]  reg_addr,
 017491     output wire [15:0] reg_wdata,
 000887     input  wire [15:0] reg_rdata,
        
            // program memory
 003435     output wire        imem_we,
 003139     output wire [7:0]  imem_addr,      // [7:6] engine, [5:0] word
 000825     output wire        imem_re,        // read request; data arrives on imem_rdata one clock later
 017491     output wire [15:0] imem_wdata,
 003858     input  wire [15:0] imem_rdata,
        
            // FIFOs
 000051     output wire [3:0]  tx_push,
 017491     output wire [15:0] tx_wdata,
 000007     input  wire [3:0]  tx_full,
~000020     output wire [3:0]  rx_pop,
~000010     input  wire [63:0] rx_rdata,
 000036     input  wire [3:0]  rx_empty,
        
 000064     output reg         err_set
        );
        
          localparam C_WREG = 4'h1;
          localparam C_RREG = 4'h2;
          localparam C_PUSH = 4'h3;
          localparam C_POP  = 4'h4;
          localparam C_WMEM = 4'h5;
          localparam C_RMEM = 4'h6;
        
 108464   reg       sck_q;
 054232   reg [2:0] bitcnt;
 017491   reg [6:0] shin;
 000798   reg [1:0] st;          // 0: command byte, 1: first byte after it, 2: data bytes
 006063   reg       ph;          // which half of a 16-bit word comes next
~000196   reg [7:0] cmd;
 003139   reg [7:0] addr;
 001313   reg [7:0] hold;
 003967   reg [7:0] out_sh;
 001536   reg       ld;          // load the next 16-bit read word in this cycle
 000825   reg       ld2;         // program memory reads: the synchronous memory answers one clock later
 000159   reg       pend_pop;    // a POP word is loaded but not yet consumed by the host
 000023   reg       pend_empty;  // ... and the FIFO was empty when it was loaded
        
 000825   wire active = !csn;
 108464   wire rise   = active && sck && !sck_q;
 108464   wire fall   = active && !sck && sck_q;
 013558   wire bc     = rise && (bitcnt == 3'd7);     // byte complete
 017491   wire [7:0] b = {shin, mosi};
        
~000196   wire [3:0] c   = cmd[7:4];
 000056   wire [1:0] eng = cmd[1:0];
          wire       _unused = &{cmd[3:2], 1'b0};
        
 874285   assign miso       = active ? out_sh[7] : 1'b0;
          assign reg_addr   = addr;
          assign reg_wdata  = {hold, b};
          assign imem_addr  = addr;
          assign imem_wdata = {hold, b};
          assign tx_wdata   = {hold, b};
        
          // word to send for read commands
 000159   reg [15:0] rd_word;
 000055   reg        rd_empty;
 886714   always @* begin
 886714     rd_word  = 16'd0;
 886714     rd_empty = 1'b0;
 886714     case (c)
 072690       C_RREG: rd_word = reg_rdata;
 017028       C_POP: begin
 017028         rd_empty = rx_empty[eng];
 017028         rd_word  = rd_empty ? 16'd0 : rx_rdata[eng*16 +: 16];
              end
 796996       default: rd_word = 16'd0;
            endcase
          end
        
          // write strobes are combinational: they fire on the clock that completes
          // the low byte of a word, while {hold, b} and addr are still valid
 006063   wire wr_word = bc && (st == 2'd2) && ph;
          assign reg_we  = wr_word && (c == C_WREG);
          assign imem_re = ld && (c == C_RMEM);
          assign imem_we = wr_word && (c == C_WMEM);
 886566   assign tx_push = (wr_word && (c == C_PUSH) && !tx_full[eng]) ? (4'd1 << eng) : 4'd0;
          // POP words are only peeked when loaded; the FIFO entry is consumed when the host
          // clocks the first bit of that word (first SCK rise of the byte). A frame that ends
          // early therefore never loses a word.
 000084   wire commit = rise && (bitcnt == 3'd0) && pend_pop;
        `ifdef BUG_SPI_POP_ON_LOAD
          assign rx_pop  = (ld && (c == C_POP) && !rd_empty) ? (4'd1 << eng) : 4'd0;   // planted bug: the old prefetch-pop
        `else
 886681   assign rx_pop  = (commit && !pend_empty) ? (4'd1 << eng) : 4'd0;
        `endif
        
 886687   always @(posedge clk) begin
 886687     err_set <= 1'b0;
 886552     if (!rst_n) begin
 000135       sck_q  <= 1'b0;
 000135       bitcnt <= 3'd0;
 000135       shin   <= 7'd0;
 000135       st     <= 2'd0;
 000135       ph     <= 1'b0;
 000135       cmd    <= 8'd0;
 000135       addr   <= 8'd0;
 000135       hold   <= 8'd0;
 000135       out_sh <= 8'd0;
 000135       ld     <= 1'b0;
 000135       ld2    <= 1'b0;
 000135       pend_pop   <= 1'b0;
 000135       pend_empty <= 1'b0;
 886552     end else begin
 886552       sck_q <= sck;
 886552       ld    <= 1'b0;
 886552       ld2   <= ld && (c == C_RMEM);
 874150       if (!active) begin
        `ifndef BUG_SPI_CS_NORESET
 012402         bitcnt <= 3'd0;
        `endif
 012402         st     <= 2'd0;
 012402         ph     <= 1'b0;
 012402         out_sh <= 8'd0;
 012402         pend_pop <= 1'b0;
 874150       end else begin
 873325         if (ld2) begin
 000825           out_sh <= imem_rdata[15:8];
 000825           hold   <= imem_rdata[7:0];
                end
 873439         if (ld && (c != C_RMEM)) begin
 000711           out_sh <= rd_word[15:8];
 000711           hold   <= rd_word[7:0];
 000552           if (c == C_POP) begin
 000159             pend_pop   <= 1'b1;
 000159             pend_empty <= rd_empty;
                  end
                end
 874066         if (commit) begin
 000084           pend_pop <= 1'b0;
 000051           if (pend_empty) err_set <= 1'b1;
                end
        
        `ifdef BUG_SPI_SHIFT_EVERY_FALL
                if (fall) begin                                       // planted bug: also shifts after the last bit
        `else
 779244         if (fall && bitcnt != 3'd0) begin
        `endif
 094906           out_sh <= {out_sh[6:0], 1'b0};
                end
        
 765686         if (rise) begin
 108464           shin   <= {shin[5:0], mosi};
 108464           bitcnt <= bitcnt + 3'd1;
                end
        
 860592         if (bc) begin
 013558           case (st)
 000798             2'd0: begin
 000798               cmd    <= b;
 000798               st     <= 2'd1;
 000798               ph     <= 1'b0;
 000798               out_sh <= 8'd0;
 000723               if (b[7:4] == C_POP) ld <= 1'b1;
                    end
 000798             2'd1: begin
 000798               st <= 2'd2;
 000798               case (c)
 000460                 C_WREG, C_WMEM: begin addr <= b; ph <= 1'b0; end
 000174                 C_RREG, C_RMEM: begin addr <= b; ph <= 1'b0; ld <= 1'b1; end
 000089                 C_PUSH:         begin hold <= b; ph <= 1'b1; end
 000075                 C_POP:          begin out_sh <= hold; ph <= 1'b1; end
%000000                 default: ;
                      endcase
                    end
 011962             default: begin
 011962               case (c)
 009230                 C_WREG, C_WMEM: begin
 004615                   if (!ph) begin
 004615                     hold <= b;
 004615                     ph   <= 1'b1;
 004615                   end else begin
        `ifndef BUG_SPI_NO_AUTOINC
 004615                     addr <= addr + 8'd1;
        `endif
 004615                     ph   <= 1'b0;
                          end
                        end
 002406                 C_RREG, C_RMEM: begin
 001203                   if (!ph) begin
 001203                     out_sh <= hold;
 001203                     ph     <= 1'b1;
 001203                   end else begin
 001203                     addr <= addr + 8'd1;
 001203                     ld   <= 1'b1;
 001203                     ph   <= 1'b0;
                          end
                        end
 000233                 C_PUSH: begin
 000161                   if (!ph) begin
 000072                     hold <= b;
 000072                     ph   <= 1'b1;
 000161                   end else begin
 000148                     if (tx_full[eng]) err_set <= 1'b1;
 000161                     ph <= 1'b0;
                          end
                        end
 000093                 C_POP: begin
 000084                   if (!ph) begin
 000009                     out_sh <= hold;
 000009                     ph     <= 1'b1;
 000084                   end else begin
 000084                     ld <= 1'b1;
 000084                     ph <= 1'b0;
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
        
