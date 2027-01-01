module tb_top;
  parameter NUM_ENGINES    = 4;   // build parameters (see src/project.v), set with -G from PARAMS
  parameter FIFO_DEPTH     = 4;
  parameter HAS_PBUF       = 1;
  parameter HAS_LINE_CODER = 1;
  parameter HAS_CRC        = 1;
  parameter CLKDIV_WIDTH   = 16;
  import uvm_pkg::*;
  import eng_pkg::*;
  logic clk = 0;
  logic rst_n = 0;
  always #5 clk = ~clk;
  // reset for 5 clocks, released in the low half of a clock (as the cocotb setup does)
  initial begin repeat (5) @(posedge clk); @(negedge clk); rst_n = 1; end

  eng_if vif (clk, rst_n);
  initial begin
    vif.enable = 0; vif.restart = 0; vif.fifo_clear = 0; vif.pins_in = 0; vif.tx_push = 0; vif.tx_wdata = 0;
    vif.rx_pop = 0; vif.host_irq_set = 0; vif.host_irq_clr = 0; vif.buf_lend = 0; vif.imem_we = 0;
    vif.imem_addr = 0; vif.imem_wdata = 0; vif.clkdiv = 0; vif.clkfrac = 0; vif.wrap_top = 0; vif.wrap_bot = 0;
    vif.start_pc = 0; vif.out_base = 0; vif.out_count = 0; vif.out_phase = 0; vif.set_base = 0; vif.set_count = 0;
    vif.side_base = 0; vif.side_count = 0; vif.side_dir = 0; vif.in_base = 0; vif.jmp_pin = 0; vif.shiftcfg = 0;
    vif.poly = 0; vif.own = 0; vif.ev_en = 0; vif.ev_pol = 0; vif.ev_pin = 0; vif.ev_pc = 0; vif.ev_src = 0; vif.tmr_tick = 0; vif.rel_start = 0; vif.tx_mode = 0;
    vif.tx_diff = 0; vif.stuff_n = 0; vif.stuff_any = 0; vif.rx_sync = 0; vif.rx_code = 0; vif.rx_nrzi = 0;
  end

  // The engine with its program memory, the partner memory used as packet buffer and the IRQ register
  tb_engine #(.FIFO_DEPTH(FIFO_DEPTH), .HAS_PBUF(HAS_PBUF), .HAS_LINE_CODER(HAS_LINE_CODER), .HAS_CRC(HAS_CRC)) dut (
    .clk(clk), .rst_n(rst_n), .enable(vif.enable), .restart(vif.restart), .fifo_clear(vif.fifo_clear),
    .clkdiv(vif.clkdiv), .clkfrac(vif.clkfrac), .wrap_top(vif.wrap_top), .wrap_bot(vif.wrap_bot),
    .start_pc(vif.start_pc), .out_base(vif.out_base), .out_count(vif.out_count), .out_phase(vif.out_phase), .set_base(vif.set_base),
    .set_count(vif.set_count), .side_base(vif.side_base), .side_count(vif.side_count), .side_dir(vif.side_dir),
    .in_base(vif.in_base), .jmp_pin(vif.jmp_pin), .shiftcfg(vif.shiftcfg), .poly(vif.poly), .own(vif.own),
    .ev_en(vif.ev_en), .ev_pol(vif.ev_pol), .ev_pin(vif.ev_pin), .ev_pc(vif.ev_pc), .ev_src(vif.ev_src), .tmr_tick(vif.tmr_tick), .rel_start(vif.rel_start), .tx_mode(vif.tx_mode),
    .tx_diff(vif.tx_diff), .stuff_n(vif.stuff_n), .stuff_any(vif.stuff_any), .rx_sync(vif.rx_sync),
    .rx_code(vif.rx_code), .rx_nrzi(vif.rx_nrzi), .pins_in(vif.pins_in), .imem_we(vif.imem_we),
    .imem_addr(vif.imem_addr), .imem_wdata(vif.imem_wdata), .host_irq_set(vif.host_irq_set),
    .host_irq_clr(vif.host_irq_clr), .tx_push(vif.tx_push), .tx_wdata(vif.tx_wdata), .rx_pop(vif.rx_pop),
    .buf_lend(vif.buf_lend), .pins_out(vif.pins_out), .pins_dir(vif.pins_dir), .irq(vif.irq),
    .tx_full(vif.tx_full), .rx_rdata(vif.rx_rdata), .rx_empty(vif.rx_empty));

  // RTL state after each rising edge, in the order of STATE in tb/03_engine/test_engine.py plus
  // irq, TX count, RX count, TX head and RX head
  always @(posedge clk) begin
    #0.5;
    vif.state = $sformatf("%0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d",
      dut.u_eng.pc,
      dut.u_eng.x,
      dut.u_eng.y,
      dut.u_eng.osr,
      dut.u_eng.osr_cnt,
      dut.u_eng.isr,
      dut.u_eng.isr_cnt,
      dut.u_eng.dly,
      dut.u_eng.timer,
      dut.u_eng.crc,
      dut.u_eng.crc_n,
      dut.u_eng.crc_buf,
      dut.u_eng.div_cnt,
      dut.u_eng.last_pins,
      dut.u_eng.irq_waiting,
      dut.u_eng.stall_q,
      dut.u_eng.ev_last,
      dut.u_eng.ev_arm,
      dut.u_eng.pins_out_r,
      dut.u_eng.cbuf,
      dut.u_eng.ccnt,
      dut.u_eng.cur,
      dut.u_eng.mact,
      dut.u_eng.line_e,
      dut.u_eng.trun,
      dut.u_eng.tlast,
      dut.u_eng.lvl_e,
      dut.u_eng.rbuf,
      dut.u_eng.rcnt,
      dut.u_eng.rprev,
      dut.u_eng.rrun,
      dut.u_eng.rlast,
      dut.u_eng.rx_lvl,
      dut.u_eng.fracc,
      dut.u_eng.stretch,
      dut.u_eng.coder_own,
      dut.pins_out,
      dut.pins_dir,
      dut.u_eng.bptr,
      dut.u_eng.bmoved,
      dut.u_eng.bmoved2,
      dut.u_eng.buf_act,
      dut.u_eng.link,
      dut.u_eng.flag,
      dut.u_eng.xt,
      dut.u_eng.jp_q,
      dut.u_eng.tmo_q,
      dut.u_eng.viol_q,
      dut.u_eng.mbusy,
      dut.irq,
`ifdef GL   // the synthesised engine is flat: the FIFO registers keep their names as escaped identifiers
      dut.u_eng.\u_txf.count ,
      dut.u_eng.\u_rxf.count ,
      dut.u_eng.\u_txf.dout ,
`else
      dut.u_eng.u_txf.count,
      dut.u_eng.u_rxf.count,
      dut.u_eng.u_txf.dout,
`endif
      dut.rx_rdata);
  end

  initial begin
    uvm_config_db#(virtual eng_if)::set(null, "*", "vif", vif);
    run_test();
  end
endmodule
