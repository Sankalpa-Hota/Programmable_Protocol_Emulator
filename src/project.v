/*
 * Copyright (c) 2026 The PEMU team
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

// PEMU: programmable protocol emulator. Four protocol engines share a 64-word
// program memory; a host loads programs and moves data over an SPI target.
// See docs/01_architecture_and_isa.md.
module tt_um_pemu_protocol_emulator (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered, so you can ignore it
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);

  localparam NE = 4;

  // ------------------------------------------------------------------
  // input synchronizer: engine pins 0-7 = uio, 8-15 = ui
  // ------------------------------------------------------------------
  wire [15:0] pins;
  pemu_sync #(.WIDTH(16)) u_sync (
      .clk(clk), .rst_n(rst_n), .d({ui_in, uio_in}), .q(pins)
  );

  // ------------------------------------------------------------------
  // host interface
  // ------------------------------------------------------------------
  wire        reg_we;
  wire [7:0]  reg_addr;
  wire [15:0] reg_wdata;
  reg  [15:0] reg_rdata;
  wire        imem_we;
  wire        imem_re;
  wire [7:0]  imem_addr;
  wire [15:0] imem_wdata;
  wire [3:0]  tx_push;
  wire [15:0] tx_wdata;
  wire [3:0]  tx_full;
  wire [3:0]  rx_pop;
  wire [63:0] rx_rdata;
  wire [3:0]  rx_empty;
  wire        host_err_set;
  wire        miso;

  reg  [3:0]  en;                       // engine enables (CTRL register)
  wire [15:0] imem_q [0:NE-1];          // each engine's program memory output
  reg  [1:0]  imem_sel_q;               // engine whose memory answers a host read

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
  wire [1:0] imem_sel     = imem_addr[7:6];
  wire       imem_access  = imem_we || imem_re;
  wire       imem_blocked = imem_access && en[imem_sel];
  always @(posedge clk) begin
    if (!rst_n)          imem_sel_q <= 2'd0;
    else if (imem_re)    imem_sel_q <= imem_sel;
  end

  // ------------------------------------------------------------------
  // global registers
  // ------------------------------------------------------------------
  reg [7:0] irq;
  reg       host_err;

  wire       wr_ctrl = reg_we && (reg_addr == 8'h00);
  wire       wr_cmd  = reg_we && (reg_addr == 8'h01);
  wire       wr_irq  = reg_we && (reg_addr == 8'h02);
  wire [3:0] restart = wr_cmd ? reg_wdata[3:0] : 4'd0;
  wire [3:0] fclear  = wr_cmd ? reg_wdata[7:4] : 4'd0;

  // ------------------------------------------------------------------
  // per-engine configuration registers
  // ------------------------------------------------------------------
  reg [15:0] r_clkdiv [0:NE-1];
  reg [11:0] r_wrap   [0:NE-1];   // {top, bottom}
  reg [5:0]  r_start  [0:NE-1];
  reg [8:0]  r_outcfg [0:NE-1];   // {count[4:0], base[3:0]}
  reg [15:0] r_setcfg [0:NE-1];   // {coder config [15:7], count[6:4], base[3:0]}
  reg [6:0]  r_side   [0:NE-1];   // {dir, count[1:0], base[3:0]}
  reg [7:0]  r_incfg  [0:NE-1];   // {jmp_pin, in_base}
  reg [13:0] r_shift  [0:NE-1];
  reg [15:0] r_own    [0:NE-1];
  reg [31:0] r_poly   [0:NE-1];
  reg [15:0] r_ev     [0:NE-1];   // {en, pol, -, -, pin[3:0], -, -, pc[5:0]}

  wire [3:0] rsel = reg_addr[7:4] - 4'd1;   // engine index of a register address
  integer i;
  always @(posedge clk) begin
    if (!rst_n) begin
      en       <= 4'd0;
      host_err <= 1'b0;
      for (i = 0; i < NE; i = i + 1) begin
        r_clkdiv[i] <= 16'd0;
        r_wrap[i]   <= {6'd63, 6'd0};
        r_start[i]  <= 6'd0;
        r_outcfg[i] <= 9'd0;
        r_setcfg[i] <= 16'd0;
        r_side[i]   <= 7'd0;
        r_incfg[i]  <= 8'd0;
        r_shift[i]  <= 14'd0;
        r_own[i]    <= 16'd0;
        r_poly[i]   <= 32'd0;
        r_ev[i]     <= 16'd0;
      end
    end else begin
      if (wr_ctrl) en <= reg_wdata[3:0];
      if (host_err_set || imem_blocked) host_err <= 1'b1;
      else if (wr_cmd && reg_wdata[8]) host_err <= 1'b0;
      for (i = 0; i < NE; i = i + 1) begin
        if (reg_we && (rsel == i[3:0])) begin
          case (reg_addr[3:0])
            4'h0: r_clkdiv[i] <= reg_wdata;
            4'h1: r_wrap[i]   <= {reg_wdata[13:8], reg_wdata[5:0]};
            4'h2: r_start[i]  <= reg_wdata[5:0];
            4'h3: r_outcfg[i] <= reg_wdata[8:0];
            4'h4: r_setcfg[i] <= reg_wdata;
            4'h5: r_side[i]   <= reg_wdata[6:0];
            4'h6: r_incfg[i]  <= reg_wdata[7:0];
            4'h7: r_shift[i]  <= reg_wdata[13:0];
            4'h8: r_own[i]    <= reg_wdata;
            4'h9: r_poly[i][15:0]  <= reg_wdata;
            4'hA: r_poly[i][31:16] <= reg_wdata;
            4'hE: r_ev[i]          <= reg_wdata & 16'hCF3F;
            default: ;
          endcase
        end
      end
    end
  end

  // ------------------------------------------------------------------
  // engines
  // ------------------------------------------------------------------
  wire [5:0]  e_pc    [0:NE-1];
  wire [5:0]  e_fetch [0:NE-1];
  wire [15:0] e_pout  [0:NE-1];
  wire [15:0] e_pdir  [0:NE-1];
  wire [7:0]  e_iset  [0:NE-1];
  wire [7:0]  e_iclr  [0:NE-1];
  wire [15:0] e_x     [0:NE-1];
  wire [31:0] e_crc   [0:NE-1];
  wire [NE-1:0] e_stall;
  wire [NE-1:0] e_dly;

  genvar g;
  generate
    for (g = 0; g < NE; g = g + 1) begin : eng
      pemu_engine u_eng (
          .clk(clk), .rst_n(rst_n),
          .enable(en[g]), .restart(restart[g]), .fifo_clear(fclear[g]),
          .clkdiv(r_clkdiv[g]),
          .wrap_top(r_wrap[g][11:6]), .wrap_bot(r_wrap[g][5:0]), .start_pc(r_start[g]),
          .out_base(r_outcfg[g][3:0]), .out_count(r_outcfg[g][8:4]),
          .set_base(r_setcfg[g][3:0]), .set_count(r_setcfg[g][6:4]),
          .side_base(r_side[g][3:0]), .side_count(r_side[g][5:4]), .side_dir(r_side[g][6]),
          .in_base(r_incfg[g][3:0]), .jmp_pin(r_incfg[g][7:4]),
          .shiftcfg(r_shift[g]), .poly(r_poly[g]), .own(r_own[g]),
          .ev_en(r_ev[g][15]), .ev_pol(r_ev[g][14]), .ev_pin(r_ev[g][11:8]), .ev_pc(r_ev[g][5:0]),
          .tx_mode(r_setcfg[g][8:7]), .tx_diff(r_setcfg[g][9]), .stuff_n(r_setcfg[g][12:10]),
          .stuff_any(r_setcfg[g][13]), .rx_sync(r_setcfg[g][14]), .rx_code(r_setcfg[g][15]),
          .fetch_pc(e_fetch[g]), .instr(imem_q[g]), .dbg_pc(e_pc[g]),
          .pins_in(pins), .pins_out(e_pout[g]), .pins_dir(e_pdir[g]),
          .irq_in(irq), .irq_set(e_iset[g]), .irq_clr(e_iclr[g]),
          .tx_push(tx_push[g]), .tx_wdata(tx_wdata), .tx_full(tx_full[g]),
          .rx_pop(rx_pop[g]), .rx_rdata(rx_rdata[g*16 +: 16]), .rx_empty(rx_empty[g]),
          .dbg_x(e_x[g]), .dbg_crc(e_crc[g]),
          .stalled(e_stall[g]), .dly_pending(e_dly[g])
      );

    end
  endgenerate

  // ------------------------------------------------------------------
  // program memories: one IHP SRAM macro per engine (explicit instances so the
  // macro names in src/config.json are simple: imem0.u_sram ... imem3.u_sram).
  // The host uses an engine's memory port only while that engine is stopped.
  // ------------------------------------------------------------------
  wire [3:0] host_here;
  assign host_here[0] = imem_access && (imem_sel == 2'd0) && !en[0];
  assign host_here[1] = imem_access && (imem_sel == 2'd1) && !en[1];
  assign host_here[2] = imem_access && (imem_sel == 2'd2) && !en[2];
  assign host_here[3] = imem_access && (imem_sel == 2'd3) && !en[3];

  pemu_imem imem0 (.clk(clk), .addr(host_here[0] ? imem_addr[5:0] : e_fetch[0]),
                   .wen(host_here[0] && imem_we), .wdata(imem_wdata), .rdata(imem_q[0]));
  pemu_imem imem1 (.clk(clk), .addr(host_here[1] ? imem_addr[5:0] : e_fetch[1]),
                   .wen(host_here[1] && imem_we), .wdata(imem_wdata), .rdata(imem_q[1]));
  pemu_imem imem2 (.clk(clk), .addr(host_here[2] ? imem_addr[5:0] : e_fetch[2]),
                   .wen(host_here[2] && imem_we), .wdata(imem_wdata), .rdata(imem_q[2]));
  pemu_imem imem3 (.clk(clk), .addr(host_here[3] ? imem_addr[5:0] : e_fetch[3]),
                   .wen(host_here[3] && imem_we), .wdata(imem_wdata), .rdata(imem_q[3]));

  // ------------------------------------------------------------------
  // IRQ flags: set wins over clear in the same cycle
  // ------------------------------------------------------------------
  wire [7:0] all_set = e_iset[0] | e_iset[1] | e_iset[2] | e_iset[3] | (wr_irq ? reg_wdata[15:8] : 8'd0);
  wire [7:0] all_clr = e_iclr[0] | e_iclr[1] | e_iclr[2] | e_iclr[3] | (wr_irq ? reg_wdata[7:0] : 8'd0);

  always @(posedge clk) begin
    if (!rst_n) irq <= 8'd0;
    else        irq <= (irq & ~all_clr) | all_set;
  end

  // ------------------------------------------------------------------
  // pin crossbar: highest-numbered owning engine drives the pin
  // ------------------------------------------------------------------
  reg [15:0] pin_val;
  reg [15:0] pin_dir;
  reg [15:0] pin_own;
  integer p, e;
  always @* begin
    pin_val = 16'd0;
    pin_dir = 16'd0;
    pin_own = 16'd0;
    for (p = 0; p < 16; p = p + 1) begin
      for (e = 0; e < NE; e = e + 1) begin
        if (r_own[e][p]) begin
          pin_val[p] = e_pout[e][p];
          pin_dir[p] = e_pdir[e][p];
          pin_own[p] = 1'b1;
        end
      end
    end
  end

  assign uio_out = pin_val[7:0];
  assign uio_oe  = pin_dir[7:0] & pin_own[7:0];
  assign uo_out  = {pin_val[15:9], miso};

  // ------------------------------------------------------------------
  // register read
  // ------------------------------------------------------------------
  reg [1:0] re;
  always @* begin
    re = reg_addr[5:4] - 2'd1;
    reg_rdata = 16'd0;
    case (reg_addr)
      8'h00: reg_rdata = {12'd0, en};
      8'h02: reg_rdata = {8'd0, irq};
      8'h03: reg_rdata = {3'd0, host_err, e_stall, ~rx_empty, tx_full};
      8'h04: reg_rdata = 16'h5045;
      8'h05: reg_rdata = pins;
      default: begin
        if (reg_addr[7:4] >= 4'd1 && reg_addr[7:4] <= 4'd4) begin
          case (reg_addr[3:0])
            4'h0: reg_rdata = r_clkdiv[re];
            4'h1: reg_rdata = {2'd0, r_wrap[re][11:6], 2'd0, r_wrap[re][5:0]};
            4'h2: reg_rdata = {10'd0, r_start[re]};
            4'h3: reg_rdata = {7'd0, r_outcfg[re]};
            4'h4: reg_rdata = r_setcfg[re];
            4'h5: reg_rdata = {9'd0, r_side[re]};
            4'h6: reg_rdata = {8'd0, r_incfg[re]};
            4'h7: reg_rdata = {2'd0, r_shift[re]};
            4'h8: reg_rdata = r_own[re];
            4'h9: reg_rdata = r_poly[re][15:0];
            4'hA: reg_rdata = r_poly[re][31:16];
            4'hB: reg_rdata = e_crc[re][15:0];
            4'hC: reg_rdata = e_crc[re][31:16];
            4'hD: reg_rdata = e_x[re];
            4'hE: reg_rdata = r_ev[re];
            4'hF: reg_rdata = {6'd0, e_dly[re], e_stall[re], 2'd0, e_pc[re]};
          endcase
        end
      end
    endcase
  end

  wire _unused = &{ena, pin_val[8], pin_dir[15:8], pin_own[15:8], 1'b0};

endmodule
