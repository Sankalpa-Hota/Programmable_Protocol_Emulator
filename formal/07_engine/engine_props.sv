// Generated free-input harness for pemu_engine: every input (program word, configuration, pins, FIFO
// traffic, buffer handshake) is free at every clock; the properties are inside (engine_internal.vh).
module engine_props (
    input wire  clk,
    input wire  rst_n,
    input wire  enable,
    input wire  restart,
    input wire  fifo_clear,
    input wire [15:0] clkdiv,
    input wire [3:0] clkfrac,
    input wire [5:0] wrap_top,
    input wire [5:0] wrap_bot,
    input wire [5:0] start_pc,
    input wire [3:0] out_base,
    input wire [4:0] out_count,
    input wire [3:0] set_base,
    input wire [2:0] set_count,
    input wire [3:0] side_base,
    input wire [1:0] side_count,
    input wire  side_dir,
    input wire [3:0] in_base,
    input wire [3:0] jmp_pin,
    input wire [13:0] shiftcfg,
    input wire [31:0] poly,
    input wire [15:0] own,
    input wire  ev_en,
    input wire  ev_pol,
    input wire [3:0] ev_pin,
    input wire [5:0] ev_pc,
    input wire [1:0] tx_mode,
    input wire  tx_diff,
    input wire [2:0] stuff_n,
    input wire  stuff_any,
    input wire  rx_sync,
    input wire  rx_code,
    input wire  rx_nrzi,
    input wire [15:0] instr,
    input wire [15:0] pins_in,
    input wire [7:0] irq_in,
    input wire  tx_push,
    input wire [15:0] tx_wdata,
    input wire  rx_pop,
    input wire  buf_ok,
    input wire  buf_rvalid,
    input wire [15:0] buf_q
);
  wire [5:0] fetch_pc;
  wire  fetch_en;
  wire [5:0] dbg_pc;
  wire [15:0] pins_out;
  wire [15:0] pins_dir;
  wire [7:0] irq_set;
  wire [7:0] irq_clr;
  wire  tx_full;
  wire [15:0] rx_rdata;
  wire  rx_empty;
  wire [5:0] buf_addr;
  wire  buf_we;
  wire [15:0] buf_wdata;
  wire  buf_act;
  wire  buf_rd;
  wire [15:0] dbg_x;
  wire [31:0] dbg_crc;
  wire  stalled;
  wire  dly_pending;
  pemu_engine dut (
    .clk(clk),
    .rst_n(rst_n),
    .enable(enable),
    .restart(restart),
    .fifo_clear(fifo_clear),
    .clkdiv(clkdiv),
    .clkfrac(clkfrac),
    .wrap_top(wrap_top),
    .wrap_bot(wrap_bot),
    .start_pc(start_pc),
    .out_base(out_base),
    .out_count(out_count),
    .set_base(set_base),
    .set_count(set_count),
    .side_base(side_base),
    .side_count(side_count),
    .side_dir(side_dir),
    .in_base(in_base),
    .jmp_pin(jmp_pin),
    .shiftcfg(shiftcfg),
    .poly(poly),
    .own(own),
    .ev_en(ev_en),
    .ev_pol(ev_pol),
    .ev_pin(ev_pin),
    .ev_pc(ev_pc),
    .tx_mode(tx_mode),
    .tx_diff(tx_diff),
    .stuff_n(stuff_n),
    .stuff_any(stuff_any),
    .rx_sync(rx_sync),
    .rx_code(rx_code),
    .rx_nrzi(rx_nrzi),
    .instr(instr),
    .pins_in(pins_in),
    .irq_in(irq_in),
    .tx_push(tx_push),
    .tx_wdata(tx_wdata),
    .rx_pop(rx_pop),
    .buf_ok(buf_ok),
    .buf_rvalid(buf_rvalid),
    .buf_q(buf_q),
    .fetch_pc(fetch_pc),
    .fetch_en(fetch_en),
    .dbg_pc(dbg_pc),
    .pins_out(pins_out),
    .pins_dir(pins_dir),
    .irq_set(irq_set),
    .irq_clr(irq_clr),
    .tx_full(tx_full),
    .rx_rdata(rx_rdata),
    .rx_empty(rx_empty),
    .buf_addr(buf_addr),
    .buf_we(buf_we),
    .buf_wdata(buf_wdata),
    .buf_act(buf_act),
    .buf_rd(buf_rd),
    .dbg_x(dbg_x),
    .dbg_crc(dbg_crc),
    .stalled(stalled),
    .dly_pending(dly_pending)
  );
endmodule
