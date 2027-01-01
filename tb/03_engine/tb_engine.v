`default_nettype none
`timescale 1ns / 1ps

// Block-level wrapper for one pemu_engine: a 256-word program memory written by the
// testbench, configuration registers driven by the testbench, and the shared IRQ flag
// register (same rule as the chip top: set wins over clear).
module tb_engine #(
    parameter FIFO_DEPTH     = 4,
    parameter HAS_PBUF       = 1,
    parameter HAS_LINE_CODER = 1,
    parameter HAS_CRC        = 1
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        enable,
    input  wire        restart,
    input  wire        fifo_clear,
    input  wire [15:0] clkdiv,
    input  wire [3:0]  clkfrac,
    input  wire [7:0]  wrap_top,
    input  wire [7:0]  wrap_bot,
    input  wire [7:0]  start_pc,
    input  wire [3:0]  out_base,
    input  wire [4:0]  out_count,
    input  wire        out_phase,
    input  wire        rel_start,
    input  wire [3:0]  set_base,
    input  wire [2:0]  set_count,
    input  wire [3:0]  side_base,
    input  wire [1:0]  side_count,
    input  wire        side_dir,
    input  wire [3:0]  in_base,
    input  wire [3:0]  jmp_pin,
    input  wire [13:0] shiftcfg,
    input  wire [31:0] poly,
    input  wire [15:0] own,
    input  wire        ev_en,
    input  wire        ev_pol,
    input  wire [3:0]  ev_pin,
    input  wire [7:0]  ev_pc,
    input  wire [1:0]  ev_src,
    input  wire        tmr_tick,
    input  wire [1:0]  tx_mode,
    input  wire        tx_diff,
    input  wire [2:0]  stuff_n,
    input  wire        stuff_any,
    input  wire        rx_sync,
    input  wire        rx_code,
    input  wire        rx_nrzi,
    input  wire [15:0] pins_in,
    input  wire        imem_we,
    input  wire [7:0]  imem_addr,
    input  wire [15:0] imem_wdata,
    input  wire [7:0]  host_irq_set,
    input  wire [7:0]  host_irq_clr,
    input  wire        tx_push,
    input  wire [15:0] tx_wdata,
    input  wire        rx_pop,
    input  wire        buf_lend,     // the partner engine is stopped: its memory may serve as packet buffer
    output wire [15:0] pins_out,
    output wire [15:0] pins_dir,
    output reg  [7:0]  irq,
    output wire        tx_full,
    output wire [15:0] rx_rdata,
    output wire        rx_empty
);

  wire [15:0] instr;
  wire [7:0]  fetch_pc, pc;
  wire        own_we, own_acc;
  wire [7:0]  e_set, e_clr;
  wire [15:0] dbg_x;
  wire [31:0] dbg_crc;
  wire        stalled, dly_pending;

  // the engine's program memory (IHP SRAM model); the bench writes it only while the engine is stopped
  // packet buffer: a second memory standing for the partner engine's program memory
  wire [7:0]  buf_addr;
  wire        buf_we, buf_act;
  wire [15:0] buf_wdata, buf_q;
  wire        buf_ok = buf_act && buf_lend;
  reg         buf_lent_q, buf_rvalid;       // as in project.v: lend_q and lend_q2
  always @(posedge clk) begin
    buf_lent_q <= rst_n && buf_ok;
    buf_rvalid <= rst_n && buf_lent_q;
  end
  // (behavioural, zero at start like the model; same timing as pemu_imem: read the clock after, write-through)
  reg [15:0] bmem [0:255];
  reg [15:0] bq;
  integer    bi;
  initial begin
    for (bi = 0; bi < 256; bi = bi + 1) bmem[bi] = 16'd0;
    bq = 16'd0;
  end
  always @(posedge clk) begin
    if (buf_ok && buf_we) begin
      bmem[buf_addr] <= buf_wdata;
      bq             <= buf_wdata;
    end else if (buf_ok) begin
      bq <= bmem[buf_addr];
    end
  end
  reg [15:0] bcap;                           // capture register of the memory output (project.v g_bcap)
  always @(posedge clk) if (buf_lent_q) bcap <= bq;
  initial bcap = 16'd0;
  assign buf_q = bcap;


  // memory read enable, as in project.v: read when the PC can change or the bench writes the
  // memory, plus one restore read after a write
  wire fetch_en;
  reg  imem_dirty;
  wire imem_ren = imem_we || fetch_en || imem_dirty;
  always @(posedge clk) begin
    if (!rst_n || imem_we || own_acc) imem_dirty <= 1'b1;
    else if (imem_ren)     imem_dirty <= 1'b0;
  end
  pemu_imem u_imem (.clk(clk), .addr(imem_we ? imem_addr : fetch_pc), .ren(imem_ren), .wen(imem_we || own_we), .wdata(imem_we ? imem_wdata : buf_wdata), .rdata(instr));

  always @(posedge clk) begin
    if (!rst_n) irq <= 8'd0;
    else        irq <= (irq & ~(e_clr | host_irq_clr)) | e_set | host_irq_set;
  end

  pemu_engine #(.FIFO_DEPTH(FIFO_DEPTH), .HAS_PBUF(HAS_PBUF), .HAS_LINE_CODER(HAS_LINE_CODER), .HAS_CRC(HAS_CRC)) u_eng (
      .clk(clk), .rst_n(rst_n),
      .enable(enable), .restart(restart), .fifo_clear(fifo_clear),
      .clkdiv(clkdiv), .clkfrac(clkfrac), .wrap_top(wrap_top), .wrap_bot(wrap_bot), .start_pc(start_pc),
      .out_base(out_base), .out_count(out_count), .out_phase(out_phase), .rel_start(rel_start), .set_base(set_base), .set_count(set_count),
      .side_base(side_base), .side_count(side_count), .side_dir(side_dir), .in_base(in_base), .jmp_pin(jmp_pin),
      .shiftcfg(shiftcfg), .poly(poly), .own(own),
      .ev_en(ev_en), .ev_pol(ev_pol), .ev_pin(ev_pin), .ev_pc(ev_pc), .ev_src(ev_src), .tmr_tick(tmr_tick),
      .tx_mode(tx_mode), .tx_diff(tx_diff), .stuff_n(stuff_n), .stuff_any(stuff_any), .rx_sync(rx_sync), .rx_code(rx_code), .rx_nrzi(rx_nrzi),
      .fetch_pc(fetch_pc), .fetch_en(fetch_en), .own_we(own_we), .own_acc(own_acc), .instr(instr), .dbg_pc(pc),
      .buf_addr(buf_addr), .buf_we(buf_we), .buf_wdata(buf_wdata), .buf_act(buf_act), .buf_rd(),
      .buf_ok(buf_ok), .buf_rvalid(buf_rvalid), .buf_q(buf_q),
      .pins_in(pins_in), .pins_out(pins_out), .pins_dir(pins_dir),
      .irq_in(irq), .irq_set(e_set), .irq_clr(e_clr),
      .tx_push(tx_push), .tx_wdata(tx_wdata), .tx_full(tx_full),
      .rx_pop(rx_pop), .rx_rdata(rx_rdata), .rx_empty(rx_empty),
      .dbg_x(dbg_x), .dbg_crc(dbg_crc),
      .stalled(stalled), .dly_pending(dly_pending)
  );

endmodule
