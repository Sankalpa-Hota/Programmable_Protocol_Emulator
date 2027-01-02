//      // verilator_coverage annotation
        /*
         * Copyright (c) 2026 The PEMU team
         * SPDX-License-Identifier: Apache-2.0
         */
        
        `default_nettype none
        
        // One engine slice: a protocol engine plus its own configuration registers and its register
        // read mux. Keeping the ~180 configuration bits next to the engine (instead of in the top
        // level) replaces several hundred cross-chip wires with a 21-wire write bus and a 16-bit
        // read word per slice (routing congestion fix, see docs 14 PPA and physical design).
        //
        // Register offsets (engine e at 0x10 * (e + 1) + offset):
        //   0 CLKDIV  1 WRAP  2 START  3 OUTCFG  4 SETCFG  5 SIDECFG  6 INCFG  7 SHIFTCFG  8 OWN
        //   9 POLY_LO  A POLY_HI  B CRC_LO (ro)  C CRC_HI (ro)  D X (ro)  E EVCFG  F STATE (ro)
        module pemu_slice #(
            parameter FIFO_DEPTH     = 4,
            parameter HAS_PBUF       = 1,
            parameter HAS_LINE_CODER = 1,
            parameter HAS_CRC        = 1,
            parameter CLKDIV_WIDTH   = 16    // bits kept of CLKDIV; the upper bits read 0
        ) (
 9177260     input  wire        clk,
~000144     input  wire        rst_n,
 000053     input  wire        enable,
 000055     input  wire        restart,
 000055     input  wire        fifo_clear,
        
            // register bus (cfg_we is already decoded for this slice)
 000636     input  wire        cfg_we,
 017744     input  wire [3:0]  cfg_addr,
 050408     input  wire [15:0] cfg_wdata,
 002682     output reg  [15:0] cfg_rdata,
        
            // program memory
 008560     output wire [7:0]  fetch_pc,
 137152     output wire        fetch_en,
 000156     output wire        own_we,
 000312     output wire        own_acc,
 005802     input  wire [15:0] instr,
        
            // packet buffer in the partner engine's program memory
~000385     output wire [7:0]  buf_addr,
 000304     output wire        buf_we,
 000637     output wire [15:0] buf_wdata,
~000006     output wire        buf_act,
 000990     output wire        buf_rd,
 000382     input  wire        buf_ok,
 000382     input  wire        buf_rvalid,
 000109     input  wire [15:0] buf_q,
        
            // pins
~667552     input  wire [15:0] pins_in,
~002148     output wire [15:0] pins_out,
~000406     output wire [15:0] pins_dir,
~000016     output wire [15:0] own,
        
            // shared IRQ flags
~000084     input  wire [7:0]  irq_in,
~000025     output wire [7:0]  irq_set,
~000001     output wire [7:0]  irq_clr,
        
            // host side of the FIFOs
 000404     input  wire        tx_push,
 050408     input  wire [15:0] tx_wdata,
 000020     output wire        tx_full,
~000404     output wire [3:0]  tx_level,
~000427     output wire [3:0]  rx_level,
 000427     input  wire        rx_pop,
 000138     output wire [15:0] rx_rdata,
 000318     output wire        rx_empty,
        
 003384     output wire        stalled
        );
        
~000025   reg [CLKDIV_WIDTH-1:0] r_clkdiv;
~000145   reg [15:0] r_wrap;    // {top, bottom}
~000009   reg [12:0] r_start;   // {timer counts ticks, clkfrac[3:0], start pc[7:0]}
~000018   reg [10:0] r_outcfg;  // {released at restart, phase, count[4:0], base[3:0]}
~000018   reg [15:0] r_setcfg;  // {coder config [15:7], count[6:4], base[3:0]}
~000009   reg [7:0]  r_side;    // {rx_nrzi, dir, count[1:0], base[3:0]}
~000014   reg [7:0]  r_incfg;   // {jmp_pin, in_base}
~000022   reg [13:0] r_shift;
~000016   reg [15:0] r_own;
~000008   reg [15:0] r_poly_lo, r_poly_hi;
~000008   wire [31:0] r_poly = {r_poly_hi, r_poly_lo};
~000009   reg [15:0] r_ev;      // {en, pol, source[1:0], pin[3:0], pc[7:0]}
        
          // One clock gate for all configuration registers of the slice: they are clocked only when the
          // host writes one of them (or during reset), and the address selects which one takes the word.
          // These ~150 flops change a few times per program load. One gate instead of one per register:
          // the saving per write is the same, and 11 fewer gates (and their clock-tree branches) per slice.
        `ifdef CG_AS_ENABLE
          `define PEMU_CG_ON(e) (e)
        `else
          `define PEMU_CG_ON(e) 1'b1
        `endif
 000780   wire en_cfg = !rst_n || cfg_we;
 001356   wire gclk_cfg;
          pemu_cg u_cg_cfg (.clk(clk), .en(en_cfg), .gclk(gclk_cfg));
~001356   always @(posedge gclk_cfg) if (`PEMU_CG_ON(en_cfg)) begin
 000720     if (!rst_n) begin
 000720       r_clkdiv  <= {CLKDIV_WIDTH{1'b0}};
 000720       r_wrap    <= {8'd63, 8'd0};
 000720       r_start   <= 13'd0;
 000720       r_outcfg  <= 11'd0;
 000720       r_setcfg  <= 16'd0;
 000720       r_side    <= 8'd0;
 000720       r_incfg   <= 8'd0;
 000720       r_shift   <= 14'd0;
 000720       r_own     <= 16'd0;
 000720       r_poly_lo <= 16'd0;
 000720       r_poly_hi <= 16'd0;
 000720       r_ev      <= 16'd0;
 000636     end else begin
 000636       case (cfg_addr)
 000053         4'h0: r_clkdiv  <= cfg_wdata[CLKDIV_WIDTH-1:0];
 000053         4'h1: r_wrap    <= cfg_wdata;
 000053         4'h2: r_start   <= {cfg_wdata[14], cfg_wdata[11:0]};
 000053         4'h3: r_outcfg  <= cfg_wdata[10:0];
 000053         4'h4: r_setcfg  <= cfg_wdata;
 000053         4'h5: r_side    <= cfg_wdata[7:0];
 000053         4'h6: r_incfg   <= cfg_wdata[7:0];
 000053         4'h7: r_shift   <= cfg_wdata[13:0];
 000053         4'h8: r_own     <= cfg_wdata;
 000053         4'h9: r_poly_lo <= cfg_wdata;
 000053         4'hA: r_poly_hi <= cfg_wdata;
 000053         4'hE: r_ev      <= cfg_wdata;
%000000         default: ;
              endcase
            end
          end
        `undef PEMU_CG_ON
        
~008560   wire [7:0]  e_pc;
 001913   wire [15:0] e_x;
~000996   wire [31:0] e_crc;
 005132   wire        e_dly;
        
~000025   wire [15:0] clkdiv16;
          generate
            if (CLKDIV_WIDTH < 16) begin : g_cdiv_ext
              assign clkdiv16 = {{(16-CLKDIV_WIDTH){1'b0}}, r_clkdiv};
            end else begin : g_cdiv_full
              assign clkdiv16 = r_clkdiv;
            end
          endgenerate
          pemu_engine #(
              .FIFO_DEPTH(FIFO_DEPTH), .HAS_PBUF(HAS_PBUF), .HAS_LINE_CODER(HAS_LINE_CODER), .HAS_CRC(HAS_CRC)
          ) u_eng (
              .clk(clk), .rst_n(rst_n),
              .enable(enable), .restart(restart), .fifo_clear(fifo_clear),
              .clkdiv(clkdiv16), .clkfrac(r_start[11:8]), .tmr_tick(r_start[12]),
              .wrap_top(r_wrap[15:8]), .wrap_bot(r_wrap[7:0]), .start_pc(r_start[7:0]),
              .out_base(r_outcfg[3:0]), .out_count(r_outcfg[8:4]), .out_phase(r_outcfg[9]), .rel_start(r_outcfg[10]),
              .set_base(r_setcfg[3:0]), .set_count(r_setcfg[6:4]),
              .side_base(r_side[3:0]), .side_count(r_side[5:4]), .side_dir(r_side[6]),
              .in_base(r_incfg[3:0]), .jmp_pin(r_incfg[7:4]),
              .shiftcfg(r_shift), .poly(r_poly), .own(r_own),
              .ev_en(r_ev[15]), .ev_pol(r_ev[14]), .ev_pin(r_ev[11:8]), .ev_pc(r_ev[7:0]), .ev_src(r_ev[13:12]),
              .tx_mode(r_setcfg[8:7]), .tx_diff(r_setcfg[9]), .stuff_n(r_setcfg[12:10]),
              .stuff_any(r_setcfg[13]), .rx_sync(r_setcfg[14]), .rx_code(r_setcfg[15]), .rx_nrzi(r_side[7]),
              .fetch_pc(fetch_pc), .fetch_en(fetch_en), .own_we(own_we), .own_acc(own_acc), .instr(instr), .dbg_pc(e_pc),
              .buf_addr(buf_addr), .buf_we(buf_we), .buf_wdata(buf_wdata), .buf_act(buf_act), .buf_rd(buf_rd),
              .buf_ok(buf_ok), .buf_rvalid(buf_rvalid), .buf_q(buf_q),
              .pins_in(pins_in), .pins_out(pins_out), .pins_dir(pins_dir),
              .irq_in(irq_in), .irq_set(irq_set), .irq_clr(irq_clr),
              .tx_push(tx_push), .tx_wdata(tx_wdata), .tx_full(tx_full), .tx_level(tx_level), .rx_level(rx_level),
              .rx_pop(rx_pop), .rx_rdata(rx_rdata), .rx_empty(rx_empty),
              .dbg_x(e_x), .dbg_crc(e_crc),
              .stalled(stalled), .dly_pending(e_dly)
          );
        
          assign own = r_own;
        
 9177404   always @* begin
 9177404     case (cfg_addr)
 185876       4'h0: cfg_rdata = clkdiv16;
 1089100       4'h1: cfg_rdata = r_wrap;
 137576       4'h2: cfg_rdata = {1'b0, r_start[12], 2'd0, r_start[11:0]};
 1845836       4'h3: cfg_rdata = {5'd0, r_outcfg};
 5252492       4'h4: cfg_rdata = r_setcfg;
 075884       4'h5: cfg_rdata = {8'd0, r_side};
 073932       4'h6: cfg_rdata = {8'd0, r_incfg};
 072736       4'h7: cfg_rdata = {2'd0, r_shift};
 068744       4'h8: cfg_rdata = r_own;
 067856       4'h9: cfg_rdata = r_poly[15:0];
 065876       4'hA: cfg_rdata = r_poly[31:16];
 067688       4'hB: cfg_rdata = e_crc[15:0];
 034404       4'hC: cfg_rdata = e_crc[31:16];
 029660       4'hD: cfg_rdata = e_x;
 052736       4'hE: cfg_rdata = r_ev;
 057008       default: cfg_rdata = {6'd0, e_dly, stalled, e_pc};
            endcase
          end
        
        endmodule
        
