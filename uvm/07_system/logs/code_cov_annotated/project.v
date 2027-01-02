//      // verilator_coverage annotation
        /*
         * Copyright (c) 2026 The PEMU team
         * SPDX-License-Identifier: Apache-2.0
         */
        
        `default_nettype none
        
        // PEMU: programmable protocol emulator. Four protocol engines with 256 words of
        // memory each; a host loads programs and moves data over an SPI target.
        // See docs/src/01_architecture.md.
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
~166888     input  wire [7:0] ui_in,    // Dedicated inputs
~004381     output wire [7:0] uo_out,   // Dedicated outputs
 004033     input  wire [7:0] uio_in,   // IOs: Input path
 002454     output wire [7:0] uio_out,  // IOs: Output path
 000406     output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
~000036     input  wire       ena,      // always 1 when the design is powered, so you can ignore it
 2294315     input  wire       clk,      // clock
~000036     input  wire       rst_n     // reset_n - low to reset
        );
        
          localparam NE = 4;                                      // array sizes; absent engines are tied off
          localparam [3:0] EMASK = 4'b1111 >> (4 - NUM_ENGINES);  // engines that exist
        
          // ------------------------------------------------------------------
          // input synchronizer: engine pins 0-7 = uio, 8-15 = ui
          // ------------------------------------------------------------------
~166888   wire [15:0] pins;
          pemu_sync #(.WIDTH(16)) u_sync (
              .clk(clk), .rst_n(rst_n), .d({ui_in, uio_in}), .q(pins)
          );
        
          // ------------------------------------------------------------------
          // host interface
          // ------------------------------------------------------------------
 000832   wire        reg_we;
 004436   wire [7:0]  reg_addr;
 012602   wire [15:0] reg_wdata;
 003465   reg  [15:0] reg_rdata;
 000953   wire        imem_we;
 000312   wire        imem_re;
 004436   wire [9:0]  imem_addr;
 012602   wire [15:0] imem_wdata;
 000315   wire [3:0]  tx_push;
 012602   wire [15:0] tx_wdata;
~000015   wire [3:0]  tx_full;
~000344   wire [3:0]  rx_pop;
~000113   wire [63:0] rx_rdata;
~000160   wire [3:0]  rx_empty;
%000000   wire        host_err_set;
 004381   wire        miso;
        
~000034   reg  [3:0]  en;                       // engine enables (CTRL register)
~004423   wire [15:0] imem_q [0:NE-1];          // each engine's program memory output
~000003   reg  [1:0]  imem_sel_q;               // engine whose memory answers a host read
        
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
 000022   wire [1:0] imem_sel     = imem_addr[9:8];
 001265   wire       imem_access  = imem_we || imem_re;
%000000   wire       imem_blocked = imem_access && en[imem_sel];
 2294315   always @(posedge clk) begin
 000180     if (!rst_n)          imem_sel_q <= 2'd0;
 2293823     else if (imem_re)    imem_sel_q <= imem_sel;
          end
        
          // ------------------------------------------------------------------
          // global registers
          // ------------------------------------------------------------------
~000021   reg [7:0] irq;
%000000   reg       host_err;
        
 000124   wire       wr_ctrl = reg_we && (reg_addr == 8'h00);
 000048   wire       wr_cmd  = reg_we && (reg_addr == 8'h01);
 000024   wire       wr_irq  = reg_we && (reg_addr == 8'h02);
 2294303   wire [3:0] restart = wr_cmd ? reg_wdata[3:0] : 4'd0;
 2294303   wire [3:0] fclear  = wr_cmd ? reg_wdata[7:4] : 4'd0;
        
          // ------------------------------------------------------------------
          // global registers (CTRL, CMD, IRQ, error); engine registers live in each slice
          // ------------------------------------------------------------------
 000104   wire [3:0] rsel = reg_addr[7:4] - 4'd1;   // engine index of a register address
 000067   wire       reg_eng = (reg_addr[7:4] >= 4'd1) && (reg_addr[7:4] <= 4'd4);
 2294315   always @(posedge clk) begin
 2294135     if (!rst_n) begin
 000180       en       <= 4'd0;
 000180       host_err <= 1'b0;
 2294135     end else begin
 2294011       if (wr_ctrl) en <= reg_wdata[3:0] & EMASK;
%000000       if (host_err_set || imem_blocked) host_err <= 1'b1;
~2294135       else if (wr_cmd && reg_wdata[8]) host_err <= 1'b0;
            end
          end
        
          // ------------------------------------------------------------------
          // engines
          // ------------------------------------------------------------------
~006987   wire [7:0]  e_fetch [0:NE-1];
~092513   wire [NE-1:0] e_fen, e_owe, e_oacc;    // e_oacc: MEM READ / WRITE OWN uses the engine's own memory
~002148   wire [15:0] e_pout  [0:NE-1];
~000228   wire [15:0] e_pdir  [0:NE-1];
~000015   wire [15:0] e_own   [0:NE-1];
~000023   wire [7:0]  e_iset  [0:NE-1];
~000001   wire [7:0]  e_iclr  [0:NE-1];
~002125   wire [15:0] e_rdata [0:NE-1];
 003176   wire [NE-1:0] e_stall;
~000344   wire [15:0] tx_level, rx_level;       // words in each engine's FIFOs, 4 bits per engine
          // packet buffer: engine g may borrow the program memory of its partner g^1 (0 with 1, 2 with 3)
~000363   wire [7:0]  e_baddr  [0:NE-1];
~000505   wire [15:0] e_bwdata [0:NE-1];
~000819   wire [NE-1:0] e_bwe, e_bact, e_brd;
 000577   wire [3:0]  host_here;
~000337   wire [NE-1:0] lend;                   // memory g serves engine g^1 this clock
~000337   reg  [NE-1:0] lend_q;                 // ... and did at the previous clock (its output is a buffer word)
          assign lend[0] = HAS_PBUF && EMASK[0] && !en[0] && !host_here[0] && e_bact[1];
          assign lend[1] = HAS_PBUF && EMASK[1] && !en[1] && !host_here[1] && e_bact[0];
          assign lend[2] = HAS_PBUF && EMASK[2] && !en[2] && !host_here[2] && e_bact[3];
          assign lend[3] = HAS_PBUF && EMASK[3] && !en[3] && !host_here[3] && e_bact[2];
~000337   reg  [NE-1:0] lend_q2;                // ... and two clocks ago: buf_cap holds a buffer word
 2294315   always @(posedge clk) begin
 2294135     if (!rst_n) begin
 000180       lend_q  <= {NE{1'b0}};
 000180       lend_q2 <= {NE{1'b0}};
 2294135     end else begin
 2294135       lend_q  <= lend;
 2294135       lend_q2 <= lend_q;
            end
          end
          // Buffer data goes to the borrowing engine through a capture register at each memory, so the
          // memory output (the owner's instruction bus, a critical path) gets one short extra load instead
          // of a long wire to the other engine. Clocked only while the memory is lent; one clock of latency.
~000109   wire [15:0] buf_cap [0:NE-1];
          genvar gc;
          generate
 179840     for (gc = 0; gc < NE; gc = gc + 1) begin : g_bcap
        `ifdef CG_AS_ENABLE
              wire cap_on = lend_q[gc];
        `else
~000036       wire cap_on = 1'b1;
        `endif
~169457       wire gclk_cap;
~000109       reg  [15:0] cap;            // no reset: used only after lend_q2 shows it holds a buffer word
              pemu_cg u_cg_cap (.clk(clk), .en(lend_q[gc]), .gclk(gclk_cap));
~179840       always @(posedge gclk_cap) if (cap_on) cap <= imem_q[gc];
              assign buf_cap[gc] = cap;
            end
          endgenerate
          // An engine whose memory was lent at the previous clock waits one clock after being enabled,
          // so that its memory output is its own instruction again.
~000034   wire [NE-1:0] en_run = en & ~lend_q;
        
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
                  .fetch_pc(e_fetch[g]), .fetch_en(e_fen[g]), .own_we(e_owe[g]), .own_acc(e_oacc[g]), .instr(imem_q[g]),
                  .buf_addr(e_baddr[g]), .buf_we(e_bwe[g]), .buf_wdata(e_bwdata[g]), .buf_act(e_bact[g]), .buf_rd(e_brd[g]),
                  .buf_ok(lend[g ^ 1]), .buf_rvalid(lend_q2[g ^ 1]), .buf_q(buf_cap[g ^ 1]),
                  .pins_in(pins), .pins_out(e_pout[g]), .pins_dir(e_pdir[g]), .own(e_own[g]),
                  .irq_in(irq), .irq_set(e_iset[g]), .irq_clr(e_iclr[g]),
                  .tx_push(tx_push[g]), .tx_wdata(tx_wdata), .tx_full(tx_full[g]),
                  .tx_level(tx_level[g*4 +: 4]), .rx_level(rx_level[g*4 +: 4]),
                  .rx_pop(rx_pop[g]), .rx_rdata(rx_rdata[g*16 +: 16]), .rx_empty(rx_empty[g]),
                  .stalled(e_stall[g])
              );
            end
 000036     for (g = NUM_ENGINES; g < NE; g = g + 1) begin : g_absent
              assign e_fetch[g] = 8'd0;   assign e_fen[g]   = 1'b0;
              assign e_pout[g]  = 16'd0;  assign e_pdir[g]  = 16'd0;  assign e_own[g] = 16'd0;
              assign e_iset[g]  = 8'd0;   assign e_iclr[g]  = 8'd0;   assign e_rdata[g] = 16'd0;
              assign e_baddr[g] = 8'd0;   assign e_bwdata[g] = 16'd0;
              assign e_bwe[g]   = 1'b0;   assign e_bact[g]  = 1'b0;   assign e_brd[g] = 1'b0;
              assign tx_full[g] = 1'b1;   assign rx_empty[g] = 1'b1;  assign rx_rdata[g*16 +: 16] = 16'd0;
              assign e_stall[g] = 1'b0;   assign tx_level[g*4 +: 4] = 4'd0;  assign rx_level[g*4 +: 4] = 4'd0;
              assign e_owe[g]   = 1'b0;   assign e_oacc[g] = 1'b0;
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
 000925   reg  [3:0] imem_dirty;
 093090   wire [3:0] imem_ren;
          generate
 330967     for (g = 0; g < NE; g = g + 1) begin : g_ren
              assign imem_ren[g] = host_here[g] || (lend[g] ? (e_brd[g ^ 1] || !lend_q[g]) : (e_fen[g] || imem_dirty[g]));
 9177260       always @(posedge clk) begin
 182143         if (!rst_n || host_here[g] || lend[g] || e_oacc[g]) imem_dirty[g] <= 1'b1;
 8664150         else if (imem_ren[g])                  imem_dirty[g] <= 1'b0;
              end
            end
          endgenerate
          pemu_imem imem0 (.clk(clk), .addr(host_here[0] ? imem_addr[7:0] : (lend[0] ? e_baddr[1] : e_fetch[0])), .ren(imem_ren[0]),
                           .wen((host_here[0] && imem_we) || (lend[0] && e_bwe[1]) || e_owe[0]),
                           .wdata(host_here[0] ? imem_wdata : (lend[0] ? e_bwdata[1] : e_bwdata[0])), .rdata(imem_q[0]));
          pemu_imem imem1 (.clk(clk), .addr(host_here[1] ? imem_addr[7:0] : (lend[1] ? e_baddr[0] : e_fetch[1])), .ren(imem_ren[1]),
                           .wen((host_here[1] && imem_we) || (lend[1] && e_bwe[0]) || e_owe[1]),
                           .wdata(host_here[1] ? imem_wdata : (lend[1] ? e_bwdata[0] : e_bwdata[1])), .rdata(imem_q[1]));
          pemu_imem imem2 (.clk(clk), .addr(host_here[2] ? imem_addr[7:0] : (lend[2] ? e_baddr[3] : e_fetch[2])), .ren(imem_ren[2]),
                           .wen((host_here[2] && imem_we) || (lend[2] && e_bwe[3]) || e_owe[2]),
                           .wdata(host_here[2] ? imem_wdata : (lend[2] ? e_bwdata[3] : e_bwdata[2])), .rdata(imem_q[2]));
          pemu_imem imem3 (.clk(clk), .addr(host_here[3] ? imem_addr[7:0] : (lend[3] ? e_baddr[2] : e_fetch[3])), .ren(imem_ren[3]),
                           .wen((host_here[3] && imem_we) || (lend[3] && e_bwe[2]) || e_owe[3]),
                           .wdata(host_here[3] ? imem_wdata : (lend[3] ? e_bwdata[2] : e_bwdata[3])), .rdata(imem_q[3]));
        
          // ------------------------------------------------------------------
          // IRQ flags: set wins over clear in the same cycle
          // ------------------------------------------------------------------
~000025   wire [7:0] all_set = e_iset[0] | e_iset[1] | e_iset[2] | e_iset[3] | (wr_irq ? reg_wdata[15:8] : 8'd0);
~000023   wire [7:0] all_clr = e_iclr[0] | e_iclr[1] | e_iclr[2] | e_iclr[3] | (wr_irq ? reg_wdata[7:0] : 8'd0);
        
 2294315   always @(posedge clk) begin
 2294135     if (!rst_n) irq <= 8'd0;
 2294135     else        irq <= (irq & ~all_clr) | all_set;
          end
        
          // ------------------------------------------------------------------
          // pin crossbar. Several engines may own a pin: they combine as on an open-drain wire, low wins. On
          // the bidirectional pins an engine that released the pin (direction 0) leaves it to the others. The
          // dedicated outputs always drive, so there every owner's value counts.
          // ------------------------------------------------------------------
~002454   reg [15:0] pin_val;
~000406   reg [15:0] pin_dir;
          integer p, e;
 678770   always @* begin
 10860320     for (p = 0; p < 16; p = p + 1) begin
 10860320       pin_val[p] = 1'b1;
 10860320       pin_dir[p] = 1'b0;
 43441280       for (e = 0; e < NE; e = e + 1) begin
 42789953         if (e_own[e][p]) begin
        `ifdef BUG_PIN_LAST_OWNER
                  pin_val[p] = e_pout[e][p];                                       // planted bug: the highest engine wins
        `else
 357742           if (!e_pout[e][p] && (e_pdir[e][p] || (p >= 8))) pin_val[p] = 1'b0;
        `endif
 557842           if (e_pdir[e][p]) pin_dir[p] = 1'b1;
                end
              end
 10208993       if (!(e_own[0][p] || e_own[1][p] || e_own[2][p] || e_own[3][p])) pin_val[p] = 1'b0;
            end
          end
        
          assign uio_out = pin_val[7:0];
          assign uio_oe  = pin_dir[7:0];
          assign uo_out  = {pin_val[15:9], miso};
        
          // ------------------------------------------------------------------
          // register read: global registers, or the selected slice's 16-bit word
          // ------------------------------------------------------------------
 2294351   always @* begin
 2294351     case (reg_addr)
 025264       8'h00:   reg_rdata = {12'd0, en};
 018650       8'h02:   reg_rdata = {8'd0, irq};
 445698       8'h03:   reg_rdata = {3'd0, host_err, e_stall, ~rx_empty, tx_full};
 1293663       8'h04:   reg_rdata = 16'h5045;
 004096       8'h05:   reg_rdata = pins;
 004147       8'h06:   reg_rdata = tx_level;
 003780       8'h07:   reg_rdata = rx_level;
 499053       default: reg_rdata = reg_eng ? e_rdata[rsel[1:0]] : 16'd0;
            endcase
          end
        
          wire _unused = &{ena, pin_val[8], pin_dir[15:8], 1'b0};
        
        endmodule
        
