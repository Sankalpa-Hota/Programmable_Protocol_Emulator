//      // verilator_coverage annotation
        /*
         * Copyright (c) 2026 The PEMU team
         * SPDX-License-Identifier: Apache-2.0
         */
        
        `default_nettype none
        
        // PEMU: programmable protocol emulator. Four protocol engines share a 64-word
        // program memory; a host loads programs and moves data over an SPI target.
        // See docs/01_architecture.pdf.
        //
        // Parameters (the defaults are the taped-out chip; the port list never changes):
        //   NUM_ENGINES     1 to 4  engines built. Engine g >= NUM_ENGINES is absent: its CTRL enable bit
        //                           reads 0, its registers read 0, its TX FIFO reads full and its RX FIFO
        //                           empty, it owns no pin and its program memory takes no access.
        //   FIFO_DEPTH      2 to 16 words in each TX and RX FIFO (a power of two)
        //   HAS_PBUF        0 or 1  packet buffer; 0 makes every MEM instruction a NOP
        //   HAS_LINE_CODER  0 or 1  NRZI, Manchester, bit stuffing and the differential pair; with 0,
        //                           TX_MODE 2 and 3 act as 1 (plain serial)
        //   HAS_CRC         0 or 1  CRC unit; with 0 the CRC register stays 0
        //   CLKDIV_WIDTH    1 to 16 bits kept of the CLKDIV register (the upper bits read 0)
        module tt_um_pemu_protocol_emulator #(
            parameter NUM_ENGINES    = 4,
            parameter FIFO_DEPTH     = 4,
            parameter HAS_PBUF       = 1,
            parameter HAS_LINE_CODER = 1,
            parameter HAS_CRC        = 1,
            parameter CLKDIV_WIDTH   = 16
        ) (
 108464     input  wire [7:0] ui_in,    // Dedicated inputs
 003916     output wire [7:0] uo_out,   // Dedicated outputs
 000015     input  wire [7:0] uio_in,   // IOs: Input path
 000028     output wire [7:0] uio_out,  // IOs: Output path
 000015     output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
~000027     input  wire       ena,      // always 1 when the design is powered, so you can ignore it
 886687     input  wire       clk,      // clock
~000027     input  wire       rst_n     // reset_n - low to reset
        );
        
          localparam NE = 4;                                      // array sizes; absent engines are tied off
          localparam [3:0] EMASK = 4'b1111 >> (4 - NUM_ENGINES);  // engines that exist
        
          // ------------------------------------------------------------------
          // input synchronizer: engine pins 0-7 = uio, 8-15 = ui
          // ------------------------------------------------------------------
 108464   wire [15:0] pins;
          pemu_sync #(.WIDTH(16)) u_sync (
              .clk(clk), .rst_n(rst_n), .d({ui_in, uio_in}), .q(pins)
          );
        
          // ------------------------------------------------------------------
          // host interface
          // ------------------------------------------------------------------
 001180   wire        reg_we;
 003139   wire [7:0]  reg_addr;
 017491   wire [15:0] reg_wdata;
 000887   reg  [15:0] reg_rdata;
 003435   wire        imem_we;
 000825   wire        imem_re;
 003139   wire [7:0]  imem_addr;
 017491   wire [15:0] imem_wdata;
 000051   wire [3:0]  tx_push;
 017491   wire [15:0] tx_wdata;
 000007   wire [3:0]  tx_full;
~000020   wire [3:0]  rx_pop;
~000010   wire [63:0] rx_rdata;
 000036   wire [3:0]  rx_empty;
 000064   wire        host_err_set;
 003916   wire        miso;
        
 000024   reg  [3:0]  en;                       // engine enables (CTRL register)
 003518   wire [15:0] imem_q [0:NE-1];          // each engine's program memory output
 000015   reg  [1:0]  imem_sel_q;               // engine whose memory answers a host read
        
          pemu_host_spi u_host (
              .clk(clk), .rst_n(rst_n),
              .sck(pins[8]), .csn(pins[9]), .mosi(pins[10]), .miso(miso),
              .reg_we(reg_we), .reg_addr(reg_addr), .reg_wdata(reg_wdata), .reg_rdata(reg_rdata),
              .imem_we(imem_we), .imem_re(imem_re), .imem_addr(imem_addr), .imem_wdata(imem_wdata),
              .imem_rdata(imem_q[imem_sel_q]),
              .tx_push(tx_push), .tx_wdata(tx_wdata), .tx_full(tx_full),
              .rx_pop(rx_pop), .rx_rdata(rx_rdata), .rx_empty(rx_empty),
              .err_set(host_err_set)
          );
        
          // Program memory access by the host is only allowed while that engine is stopped
          // (the memory has one port, used by the engine for fetching while it runs).
 000081   wire [1:0] imem_sel     = imem_addr[7:6];
 004260   wire       imem_access  = imem_we || imem_re;
 000036   wire       imem_blocked = imem_access && en[imem_sel];
 886687   always @(posedge clk) begin
 000135     if (!rst_n)          imem_sel_q <= 2'd0;
 885727     else if (imem_re)    imem_sel_q <= imem_sel;
          end
        
          // ------------------------------------------------------------------
          // global registers
          // ------------------------------------------------------------------
 000031   reg [7:0] irq;
 000054   reg       host_err;
        
 000090   wire       wr_ctrl = reg_we && (reg_addr == 8'h00);
 000084   wire       wr_cmd  = reg_we && (reg_addr == 8'h01);
 000067   wire       wr_irq  = reg_we && (reg_addr == 8'h02);
 886630   wire [3:0] restart = wr_cmd ? reg_wdata[3:0] : 4'd0;
 886630   wire [3:0] fclear  = wr_cmd ? reg_wdata[7:4] : 4'd0;
        
          // ------------------------------------------------------------------
          // global registers (CTRL, CMD, IRQ, error); engine registers live in each slice
          // ------------------------------------------------------------------
 000198   wire [3:0] rsel = reg_addr[7:4] - 4'd1;   // engine index of a register address
 000069   wire       reg_eng = (reg_addr[7:4] >= 4'd1) && (reg_addr[7:4] <= 4'd4);
 886687   always @(posedge clk) begin
 886552     if (!rst_n) begin
 000135       en       <= 4'd0;
 000135       host_err <= 1'b0;
 886552     end else begin
 886462       if (wr_ctrl) en <= reg_wdata[3:0] & EMASK;
 000100       if (host_err_set || imem_blocked) host_err <= 1'b1;
 886401       else if (wr_cmd && reg_wdata[8]) host_err <= 1'b0;
            end
          end
        
          // ------------------------------------------------------------------
          // engines
          // ------------------------------------------------------------------
 003654   wire [5:0]  e_fetch [0:NE-1];
 012784   wire [NE-1:0] e_fen;
~001190   wire [15:0] e_pout  [0:NE-1];
~000048   wire [15:0] e_pdir  [0:NE-1];
~000012   wire [15:0] e_own   [0:NE-1];
~000524   wire [7:0]  e_iset  [0:NE-1];
~000016   wire [7:0]  e_iclr  [0:NE-1];
 000923   wire [15:0] e_rdata [0:NE-1];
 000075   wire [NE-1:0] e_stall;
          // packet buffer: engine g may borrow the program memory of its partner g^1 (0 with 1, 2 with 3)
~000013   wire [5:0]  e_baddr  [0:NE-1];
 000121   wire [15:0] e_bwdata [0:NE-1];
~000078   wire [NE-1:0] e_bwe, e_bact, e_brd;
 001194   wire [3:0]  host_here;
~000022   wire [NE-1:0] lend;                   // memory g serves engine g^1 this clock
~000022   reg  [NE-1:0] lend_q;                 // ... and did at the previous clock (its output is a buffer word)
          assign lend[0] = HAS_PBUF && EMASK[0] && !en[0] && !host_here[0] && e_bact[1];
          assign lend[1] = HAS_PBUF && EMASK[1] && !en[1] && !host_here[1] && e_bact[0];
          assign lend[2] = HAS_PBUF && EMASK[2] && !en[2] && !host_here[2] && e_bact[3];
          assign lend[3] = HAS_PBUF && EMASK[3] && !en[3] && !host_here[3] && e_bact[2];
~000022   reg  [NE-1:0] lend_q2;                // ... and two clocks ago: buf_cap holds a buffer word
 886687   always @(posedge clk) begin
 886552     if (!rst_n) begin
 000135       lend_q  <= {NE{1'b0}};
 000135       lend_q2 <= {NE{1'b0}};
 886552     end else begin
 886552       lend_q  <= lend;
 886552       lend_q2 <= lend_q;
            end
          end
          // Buffer data goes to the borrowing engine through a capture register at each memory, so the
          // memory output (the owner's instruction bus, a critical path) gets one short extra load instead
          // of a long wire to the other engine. Clocked only while the memory is lent; one clock of latency.
~000014   wire [15:0] buf_cap [0:NE-1];
          genvar gc;
          generate
 050121     for (gc = 0; gc < NE; gc = gc + 1) begin : g_bcap
        `ifdef CG_AS_ENABLE
              wire cap_on = lend_q[gc];
        `else
~000027       wire cap_on = 1'b1;
        `endif
 021326       wire gclk_cap;
~000014       reg  [15:0] cap;            // no reset: used only after lend_q2 shows it holds a buffer word
              pemu_cg u_cg_cap (.clk(clk), .en(lend_q[gc]), .gclk(gclk_cap));
~050121       always @(posedge gclk_cap) if (cap_on) cap <= imem_q[gc];
              assign buf_cap[gc] = cap;
            end
          endgenerate
          // An engine whose memory was lent at the previous clock waits one clock after being enabled,
          // so that its memory output is its own instruction again.
 000024   wire [NE-1:0] en_run = en & ~lend_q;
        
          genvar g;
          generate
            for (g = 0; g < NUM_ENGINES; g = g + 1) begin : eng
              pemu_slice #(
                  .FIFO_DEPTH(FIFO_DEPTH), .HAS_PBUF(HAS_PBUF), .HAS_LINE_CODER(HAS_LINE_CODER),
                  .HAS_CRC(HAS_CRC), .CLKDIV_WIDTH(CLKDIV_WIDTH)
              ) u_slice (
                  .clk(clk), .rst_n(rst_n),
                  .enable(en_run[g]), .restart(restart[g]), .fifo_clear(fclear[g]),
                  .cfg_we(reg_we && reg_eng && (rsel == g)), .cfg_addr(reg_addr[3:0]), .cfg_wdata(reg_wdata),
                  .cfg_rdata(e_rdata[g]),
                  .fetch_pc(e_fetch[g]), .fetch_en(e_fen[g]), .instr(imem_q[g]),
                  .buf_addr(e_baddr[g]), .buf_we(e_bwe[g]), .buf_wdata(e_bwdata[g]), .buf_act(e_bact[g]), .buf_rd(e_brd[g]),
                  .buf_ok(lend[g ^ 1]), .buf_rvalid(lend_q2[g ^ 1]), .buf_q(buf_cap[g ^ 1]),
                  .pins_in(pins), .pins_out(e_pout[g]), .pins_dir(e_pdir[g]), .own(e_own[g]),
                  .irq_in(irq), .irq_set(e_iset[g]), .irq_clr(e_iclr[g]),
                  .tx_push(tx_push[g]), .tx_wdata(tx_wdata), .tx_full(tx_full[g]),
                  .rx_pop(rx_pop[g]), .rx_rdata(rx_rdata[g*16 +: 16]), .rx_empty(rx_empty[g]),
                  .stalled(e_stall[g])
              );
            end
 000027     for (g = NUM_ENGINES; g < NE; g = g + 1) begin : g_absent
              assign e_fetch[g] = 6'd0;   assign e_fen[g]   = 1'b0;
              assign e_pout[g]  = 16'd0;  assign e_pdir[g]  = 16'd0;  assign e_own[g] = 16'd0;
              assign e_iset[g]  = 8'd0;   assign e_iclr[g]  = 8'd0;   assign e_rdata[g] = 16'd0;
              assign e_baddr[g] = 6'd0;   assign e_bwdata[g] = 16'd0;
              assign e_bwe[g]   = 1'b0;   assign e_bact[g]  = 1'b0;   assign e_brd[g] = 1'b0;
              assign tx_full[g] = 1'b1;   assign rx_empty[g] = 1'b1;  assign rx_rdata[g*16 +: 16] = 16'd0;
              assign e_stall[g] = 1'b0;
            end
          endgenerate
        
          // ------------------------------------------------------------------
          // program memories: one IHP SRAM macro per engine (explicit instances so the
          // macro names in src/config.json are simple: imem0.u_sram ... imem3.u_sram).
          // The host uses an engine's memory port only while that engine is stopped.
          // ------------------------------------------------------------------
          assign host_here[0] = EMASK[0] && imem_access && (imem_sel == 2'd0) && !en[0];
          assign host_here[1] = EMASK[1] && imem_access && (imem_sel == 2'd1) && !en[1];
          assign host_here[2] = EMASK[2] && imem_access && (imem_sel == 2'd2) && !en[2];
          assign host_here[3] = EMASK[3] && imem_access && (imem_sel == 2'd3) && !en[3];
          // Read enable: each SRAM read costs about 11 pJ, so a memory reads only when it must:
          //  - the host uses it;
          //  - it is lent as packet buffer (lend): on the first lent clock, and in the clock after the
          //    borrower's pointer moved (e_brd); otherwise its output still holds the word at the pointer;
          //  - its own engine's PC can change (e_fen), plus one restore read after the host or a borrower
          //    used it (imem_dirty), while en_run holds the engine for that clock.
          // A stopped engine's memory that is not lent does not read at all.
 001209   reg  [3:0] imem_dirty;
 013760   wire [3:0] imem_ren;
          generate
 166861     for (g = 0; g < NE; g = g + 1) begin : g_ren
              assign imem_ren[g] = host_here[g] || (lend[g] ? (e_brd[g ^ 1] || !lend_q[g]) : (e_fen[g] || imem_dirty[g]));
 3546748       always @(posedge clk) begin
 054892         if (!rst_n || host_here[g] || lend[g]) imem_dirty[g] <= 1'b1;
 3324995         else if (imem_ren[g])                  imem_dirty[g] <= 1'b0;
              end
            end
          endgenerate
          pemu_imem imem0 (.clk(clk), .addr(host_here[0] ? imem_addr[5:0] : (lend[0] ? e_baddr[1] : e_fetch[0])), .ren(imem_ren[0]),
                           .wen((host_here[0] && imem_we) || (lend[0] && e_bwe[1])),
                           .wdata(host_here[0] ? imem_wdata : e_bwdata[1]), .rdata(imem_q[0]));
          pemu_imem imem1 (.clk(clk), .addr(host_here[1] ? imem_addr[5:0] : (lend[1] ? e_baddr[0] : e_fetch[1])), .ren(imem_ren[1]),
                           .wen((host_here[1] && imem_we) || (lend[1] && e_bwe[0])),
                           .wdata(host_here[1] ? imem_wdata : e_bwdata[0]), .rdata(imem_q[1]));
          pemu_imem imem2 (.clk(clk), .addr(host_here[2] ? imem_addr[5:0] : (lend[2] ? e_baddr[3] : e_fetch[2])), .ren(imem_ren[2]),
                           .wen((host_here[2] && imem_we) || (lend[2] && e_bwe[3])),
                           .wdata(host_here[2] ? imem_wdata : e_bwdata[3]), .rdata(imem_q[2]));
          pemu_imem imem3 (.clk(clk), .addr(host_here[3] ? imem_addr[5:0] : (lend[3] ? e_baddr[2] : e_fetch[3])), .ren(imem_ren[3]),
                           .wen((host_here[3] && imem_we) || (lend[3] && e_bwe[2])),
                           .wdata(host_here[3] ? imem_wdata : e_bwdata[2]), .rdata(imem_q[3]));
        
          // ------------------------------------------------------------------
          // IRQ flags: set wins over clear in the same cycle
          // ------------------------------------------------------------------
 000546   wire [7:0] all_set = e_iset[0] | e_iset[1] | e_iset[2] | e_iset[3] | (wr_irq ? reg_wdata[15:8] : 8'd0);
 000055   wire [7:0] all_clr = e_iclr[0] | e_iclr[1] | e_iclr[2] | e_iclr[3] | (wr_irq ? reg_wdata[7:0] : 8'd0);
        
 886687   always @(posedge clk) begin
 886552     if (!rst_n) irq <= 8'd0;
 886552     else        irq <= (irq & ~all_clr) | all_set;
          end
        
          // ------------------------------------------------------------------
          // pin crossbar: highest-numbered owning engine drives the pin
          // ------------------------------------------------------------------
 000086   reg [15:0] pin_val;
 000015   reg [15:0] pin_dir;
~000013   reg [15:0] pin_own;
          integer p, e;
 137755   always @* begin
 137755     pin_val = 16'd0;
 137755     pin_dir = 16'd0;
 137755     pin_own = 16'd0;
 2204080     for (p = 0; p < 16; p = p + 1) begin
 8816320       for (e = 0; e < NE; e = e + 1) begin
 6262218         if (e_own[e][p]) begin
 2554102           pin_val[p] = e_pout[e][p];
 2554102           pin_dir[p] = e_pdir[e][p];
 2554102           pin_own[p] = 1'b1;
                end
              end
            end
          end
        
          assign uio_out = pin_val[7:0];
          assign uio_oe  = pin_dir[7:0] & pin_own[7:0];
          assign uo_out  = {pin_val[15:9], miso};
        
          // ------------------------------------------------------------------
          // register read: global registers, or the selected slice's 16-bit word
          // ------------------------------------------------------------------
 886714   always @* begin
 886714     case (reg_addr)
 024657       8'h00:   reg_rdata = {12'd0, en};
 029156       8'h02:   reg_rdata = {8'd0, irq};
 046907       8'h03:   reg_rdata = {3'd0, host_err, e_stall, ~rx_empty, tx_full};
 021750       8'h04:   reg_rdata = 16'h5045;
 004044       8'h05:   reg_rdata = pins;
 760200       default: reg_rdata = reg_eng ? e_rdata[rsel[1:0]] : 16'd0;
            endcase
          end
        
          wire _unused = &{ena, pin_val[8], pin_dir[15:8], pin_own[15:8], 1'b0};
        
        endmodule
        
