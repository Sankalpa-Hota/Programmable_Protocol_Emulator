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
module pemu_slice (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        enable,
    input  wire        restart,
    input  wire        fifo_clear,

    // register bus (cfg_we is already decoded for this slice)
    input  wire        cfg_we,
    input  wire [3:0]  cfg_addr,
    input  wire [15:0] cfg_wdata,
    output reg  [15:0] cfg_rdata,

    // program memory
    output wire [5:0]  fetch_pc,
    output wire        fetch_en,
    input  wire [15:0] instr,

    // pins
    input  wire [15:0] pins_in,
    output wire [15:0] pins_out,
    output wire [15:0] pins_dir,
    output wire [15:0] own,

    // shared IRQ flags
    input  wire [7:0]  irq_in,
    output wire [7:0]  irq_set,
    output wire [7:0]  irq_clr,

    // host side of the FIFOs
    input  wire        tx_push,
    input  wire [15:0] tx_wdata,
    output wire        tx_full,
    input  wire        rx_pop,
    output wire [15:0] rx_rdata,
    output wire        rx_empty,

    output wire        stalled
);

  reg [15:0] r_clkdiv;
  reg [11:0] r_wrap;    // {top, bottom}
  reg [9:0]  r_start;   // {clkfrac[3:0], start pc[5:0]}
  reg [8:0]  r_outcfg;  // {count[4:0], base[3:0]}
  reg [15:0] r_setcfg;  // {coder config [15:7], count[6:4], base[3:0]}
  reg [7:0]  r_side;    // {rx_nrzi, dir, count[1:0], base[3:0]}
  reg [7:0]  r_incfg;   // {jmp_pin, in_base}
  reg [13:0] r_shift;
  reg [15:0] r_own;
  reg [15:0] r_poly_lo, r_poly_hi;
  wire [31:0] r_poly = {r_poly_hi, r_poly_lo};
  reg [15:0] r_ev;      // {en, pol, -, -, pin[3:0], -, -, pc[5:0]}

  // Each configuration register has its own clock gate: it is clocked only when the host
  // writes it (or during reset). These ~150 flops per slice change a few times per program
  // load, so gating removes almost all of their clock power and their hold multiplexers.
`ifdef CG_AS_ENABLE
  `define PEMU_CG_ON(e) (e)
`else
  `define PEMU_CG_ON(e) 1'b1
`endif
  wire en_cfg0 = !rst_n || (cfg_we && (cfg_addr == 4'h0));
  wire gclk_cfg0;
  pemu_cg u_cg_cfg0 (.clk(clk), .en(en_cfg0), .gclk(gclk_cfg0));
  always @(posedge gclk_cfg0) if (`PEMU_CG_ON(en_cfg0)) r_clkdiv <= !rst_n ? 16'd0 : cfg_wdata;
  wire en_cfg1 = !rst_n || (cfg_we && (cfg_addr == 4'h1));
  wire gclk_cfg1;
  pemu_cg u_cg_cfg1 (.clk(clk), .en(en_cfg1), .gclk(gclk_cfg1));
  always @(posedge gclk_cfg1) if (`PEMU_CG_ON(en_cfg1)) r_wrap <= !rst_n ? {6'd63, 6'd0} : {cfg_wdata[13:8], cfg_wdata[5:0]};
  wire en_cfg2 = !rst_n || (cfg_we && (cfg_addr == 4'h2));
  wire gclk_cfg2;
  pemu_cg u_cg_cfg2 (.clk(clk), .en(en_cfg2), .gclk(gclk_cfg2));
  always @(posedge gclk_cfg2) if (`PEMU_CG_ON(en_cfg2)) r_start <= !rst_n ? 10'd0 : {cfg_wdata[11:8], cfg_wdata[5:0]};
  wire en_cfg3 = !rst_n || (cfg_we && (cfg_addr == 4'h3));
  wire gclk_cfg3;
  pemu_cg u_cg_cfg3 (.clk(clk), .en(en_cfg3), .gclk(gclk_cfg3));
  always @(posedge gclk_cfg3) if (`PEMU_CG_ON(en_cfg3)) r_outcfg <= !rst_n ? 9'd0 : cfg_wdata[8:0];
  wire en_cfg4 = !rst_n || (cfg_we && (cfg_addr == 4'h4));
  wire gclk_cfg4;
  pemu_cg u_cg_cfg4 (.clk(clk), .en(en_cfg4), .gclk(gclk_cfg4));
  always @(posedge gclk_cfg4) if (`PEMU_CG_ON(en_cfg4)) r_setcfg <= !rst_n ? 16'd0 : cfg_wdata;
  wire en_cfg5 = !rst_n || (cfg_we && (cfg_addr == 4'h5));
  wire gclk_cfg5;
  pemu_cg u_cg_cfg5 (.clk(clk), .en(en_cfg5), .gclk(gclk_cfg5));
  always @(posedge gclk_cfg5) if (`PEMU_CG_ON(en_cfg5)) r_side <= !rst_n ? 8'd0 : cfg_wdata[7:0];
  wire en_cfg6 = !rst_n || (cfg_we && (cfg_addr == 4'h6));
  wire gclk_cfg6;
  pemu_cg u_cg_cfg6 (.clk(clk), .en(en_cfg6), .gclk(gclk_cfg6));
  always @(posedge gclk_cfg6) if (`PEMU_CG_ON(en_cfg6)) r_incfg <= !rst_n ? 8'd0 : cfg_wdata[7:0];
  wire en_cfg7 = !rst_n || (cfg_we && (cfg_addr == 4'h7));
  wire gclk_cfg7;
  pemu_cg u_cg_cfg7 (.clk(clk), .en(en_cfg7), .gclk(gclk_cfg7));
  always @(posedge gclk_cfg7) if (`PEMU_CG_ON(en_cfg7)) r_shift <= !rst_n ? 14'd0 : cfg_wdata[13:0];
  wire en_cfg8 = !rst_n || (cfg_we && (cfg_addr == 4'h8));
  wire gclk_cfg8;
  pemu_cg u_cg_cfg8 (.clk(clk), .en(en_cfg8), .gclk(gclk_cfg8));
  always @(posedge gclk_cfg8) if (`PEMU_CG_ON(en_cfg8)) r_own <= !rst_n ? 16'd0 : cfg_wdata;
  wire en_cfg9 = !rst_n || (cfg_we && (cfg_addr == 4'h9));
  wire gclk_cfg9;
  pemu_cg u_cg_cfg9 (.clk(clk), .en(en_cfg9), .gclk(gclk_cfg9));
  always @(posedge gclk_cfg9) if (`PEMU_CG_ON(en_cfg9)) r_poly_lo <= !rst_n ? 16'd0 : cfg_wdata;
  wire en_cfg10 = !rst_n || (cfg_we && (cfg_addr == 4'hA));
  wire gclk_cfg10;
  pemu_cg u_cg_cfg10 (.clk(clk), .en(en_cfg10), .gclk(gclk_cfg10));
  always @(posedge gclk_cfg10) if (`PEMU_CG_ON(en_cfg10)) r_poly_hi <= !rst_n ? 16'd0 : cfg_wdata;
  wire en_cfg11 = !rst_n || (cfg_we && (cfg_addr == 4'hE));
  wire gclk_cfg11;
  pemu_cg u_cg_cfg11 (.clk(clk), .en(en_cfg11), .gclk(gclk_cfg11));
  always @(posedge gclk_cfg11) if (`PEMU_CG_ON(en_cfg11)) r_ev <= !rst_n ? 16'd0 : cfg_wdata & 16'hCF3F;
`undef PEMU_CG_ON

  wire [5:0]  e_pc;
  wire [15:0] e_x;
  wire [31:0] e_crc;
  wire        e_dly;

  pemu_engine u_eng (
      .clk(clk), .rst_n(rst_n),
      .enable(enable), .restart(restart), .fifo_clear(fifo_clear),
      .clkdiv(r_clkdiv), .clkfrac(r_start[9:6]),
      .wrap_top(r_wrap[11:6]), .wrap_bot(r_wrap[5:0]), .start_pc(r_start[5:0]),
      .out_base(r_outcfg[3:0]), .out_count(r_outcfg[8:4]),
      .set_base(r_setcfg[3:0]), .set_count(r_setcfg[6:4]),
      .side_base(r_side[3:0]), .side_count(r_side[5:4]), .side_dir(r_side[6]),
      .in_base(r_incfg[3:0]), .jmp_pin(r_incfg[7:4]),
      .shiftcfg(r_shift), .poly(r_poly), .own(r_own),
      .ev_en(r_ev[15]), .ev_pol(r_ev[14]), .ev_pin(r_ev[11:8]), .ev_pc(r_ev[5:0]),
      .tx_mode(r_setcfg[8:7]), .tx_diff(r_setcfg[9]), .stuff_n(r_setcfg[12:10]),
      .stuff_any(r_setcfg[13]), .rx_sync(r_setcfg[14]), .rx_code(r_setcfg[15]), .rx_nrzi(r_side[7]),
      .fetch_pc(fetch_pc), .fetch_en(fetch_en), .instr(instr), .dbg_pc(e_pc),
      .pins_in(pins_in), .pins_out(pins_out), .pins_dir(pins_dir),
      .irq_in(irq_in), .irq_set(irq_set), .irq_clr(irq_clr),
      .tx_push(tx_push), .tx_wdata(tx_wdata), .tx_full(tx_full),
      .rx_pop(rx_pop), .rx_rdata(rx_rdata), .rx_empty(rx_empty),
      .dbg_x(e_x), .dbg_crc(e_crc),
      .stalled(stalled), .dly_pending(e_dly)
  );

  assign own = r_own;

  always @* begin
    case (cfg_addr)
      4'h0: cfg_rdata = r_clkdiv;
      4'h1: cfg_rdata = {2'd0, r_wrap[11:6], 2'd0, r_wrap[5:0]};
      4'h2: cfg_rdata = {4'd0, r_start[9:6], 2'd0, r_start[5:0]};
      4'h3: cfg_rdata = {7'd0, r_outcfg};
      4'h4: cfg_rdata = r_setcfg;
      4'h5: cfg_rdata = {8'd0, r_side};
      4'h6: cfg_rdata = {8'd0, r_incfg};
      4'h7: cfg_rdata = {2'd0, r_shift};
      4'h8: cfg_rdata = r_own;
      4'h9: cfg_rdata = r_poly[15:0];
      4'hA: cfg_rdata = r_poly[31:16];
      4'hB: cfg_rdata = e_crc[15:0];
      4'hC: cfg_rdata = e_crc[31:16];
      4'hD: cfg_rdata = e_x;
      4'hE: cfg_rdata = r_ev;
      default: cfg_rdata = {6'd0, e_dly, stalled, 2'd0, e_pc};
    endcase
  end

endmodule
