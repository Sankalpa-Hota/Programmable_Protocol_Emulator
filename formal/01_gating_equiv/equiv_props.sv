// Item 1: the slice with real gated clocks (latch clock-gate model, every gate a clock) against the same
// RTL built with CG_AS_ENABLE (gates as plain enables). Same free inputs; outputs must match every clock.
module equiv_props (
  input wire clk,
  input wire rst_n,
  input wire enable,
  input wire restart,
  input wire fifo_clear,
  input wire cfg_we,
  input wire [3:0] cfg_addr,
  input wire [15:0] cfg_wdata,
  input wire [15:0] instr,
  input wire buf_ok,
  input wire buf_rvalid,
  input wire [15:0] buf_q,
  input wire [15:0] pins_in,
  input wire [7:0] irq_in,
  input wire tx_push,
  input wire [15:0] tx_wdata,
  input wire rx_pop);
  wire [15:0] a_cfg_rdata, b_cfg_rdata;
  wire [7:0] a_fetch_pc, b_fetch_pc;
  wire a_fetch_en, b_fetch_en;
  wire a_own_we, b_own_we;
  wire a_own_acc, b_own_acc;
  wire [7:0] a_buf_addr, b_buf_addr;
  wire a_buf_we, b_buf_we;
  wire [15:0] a_buf_wdata, b_buf_wdata;
  wire a_buf_act, b_buf_act;
  wire a_buf_rd, b_buf_rd;
  wire [15:0] a_pins_out, b_pins_out;
  wire [15:0] a_pins_dir, b_pins_dir;
  wire [15:0] a_own, b_own;
  wire [7:0] a_irq_set, b_irq_set;
  wire [7:0] a_irq_clr, b_irq_clr;
  wire a_tx_full, b_tx_full;
  wire [3:0] a_tx_level, b_tx_level;
  wire [3:0] a_rx_level, b_rx_level;
  wire [15:0] a_rx_rdata, b_rx_rdata;
  wire a_rx_empty, b_rx_empty;
  wire a_stalled, b_stalled;
  pemu_slice   a (.clk(clk), .rst_n(rst_n), .enable(enable), .restart(restart), .fifo_clear(fifo_clear), .cfg_we(cfg_we), .cfg_addr(cfg_addr), .cfg_wdata(cfg_wdata), .instr(instr), .buf_ok(buf_ok), .buf_rvalid(buf_rvalid), .buf_q(buf_q), .pins_in(pins_in), .irq_in(irq_in), .tx_push(tx_push), .tx_wdata(tx_wdata), .rx_pop(rx_pop), .cfg_rdata(a_cfg_rdata), .fetch_pc(a_fetch_pc), .fetch_en(a_fetch_en), .own_we(a_own_we), .own_acc(a_own_acc), .buf_addr(a_buf_addr), .buf_we(a_buf_we), .buf_wdata(a_buf_wdata), .buf_act(a_buf_act), .buf_rd(a_buf_rd), .pins_out(a_pins_out), .pins_dir(a_pins_dir), .own(a_own), .irq_set(a_irq_set), .irq_clr(a_irq_clr), .tx_full(a_tx_full), .tx_level(a_tx_level), .rx_level(a_rx_level), .rx_rdata(a_rx_rdata), .rx_empty(a_rx_empty), .stalled(a_stalled));
  pemu_slice_g b (.clk(clk), .rst_n(rst_n), .enable(enable), .restart(restart), .fifo_clear(fifo_clear), .cfg_we(cfg_we), .cfg_addr(cfg_addr), .cfg_wdata(cfg_wdata), .instr(instr), .buf_ok(buf_ok), .buf_rvalid(buf_rvalid), .buf_q(buf_q), .pins_in(pins_in), .irq_in(irq_in), .tx_push(tx_push), .tx_wdata(tx_wdata), .rx_pop(rx_pop), .cfg_rdata(b_cfg_rdata), .fetch_pc(b_fetch_pc), .fetch_en(b_fetch_en), .own_we(b_own_we), .own_acc(b_own_acc), .buf_addr(b_buf_addr), .buf_we(b_buf_we), .buf_wdata(b_buf_wdata), .buf_act(b_buf_act), .buf_rd(b_buf_rd), .pins_out(b_pins_out), .pins_dir(b_pins_dir), .own(b_own), .irq_set(b_irq_set), .irq_clr(b_irq_clr), .tx_full(b_tx_full), .tx_level(b_tx_level), .rx_level(b_rx_level), .rx_rdata(b_rx_rdata), .rx_empty(b_rx_empty), .stalled(b_stalled));
  reg [3:0] f_n = 0;
  always @(posedge clk) if (f_n != 4'd15) f_n <= f_n + 4'd1;
  always @(*) if (f_n < 4'd2) assume (!rst_n);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_cfg_rdata == b_cfg_rdata);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_fetch_pc == b_fetch_pc);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_fetch_en == b_fetch_en);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_own_we == b_own_we);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_own_acc == b_own_acc);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_buf_addr == b_buf_addr);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_buf_we == b_buf_we);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_buf_wdata == b_buf_wdata);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_buf_act == b_buf_act);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_buf_rd == b_buf_rd);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_pins_out == b_pins_out);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_pins_dir == b_pins_dir);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_own == b_own);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_irq_set == b_irq_set);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_irq_clr == b_irq_clr);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_tx_full == b_tx_full);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_tx_level == b_tx_level);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_rx_level == b_rx_level);
  always @(posedge clk) if (f_n >= 4'd2 && !a_rx_empty) assert (a_rx_rdata == b_rx_rdata);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_rx_empty == b_rx_empty);
  always @(posedge clk) if (f_n >= 4'd2) assert (a_stalled == b_stalled);
endmodule
