package chip_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  `include "pemu_coverage.sv"
  `include "pemu_py.svh"

  // Shared state: functional coverage and observer counters (the observer runs in tb_top).
  class chip_globals;
    static pemu_coverage cov;
    static int obs_checks, obs_errors, obs_cycles, mem_ops;
    static bit obs_on = 1;
  endclass

  localparam int REG_CTRL = 0, REG_CMD = 1, REG_IRQ = 2, REG_STATUS = 3, REG_ID = 4, REG_PINS = 5;
  function automatic int eng_base(int e); return 16 * (e + 1); endfunction

  // ---------------- one action for the pin-level driver ----------------
  typedef enum {XFER, PINS, WAIT} act_e;
  class chip_item extends uvm_sequence_item;
    act_e         kind;
    byte unsigned tx[$];
    byte unsigned rx[$];
    int           half;
    bit [4:0]     ui_hi;           // engine pins 11..15 on ui[7:3]
    bit [7:0]     uio;             // engine pins 0..7 when nobody drives them
    int           clocks;
    `uvm_object_utils(chip_item)
    function new(string name = "chip_item"); super.new(name); half = 4; endfunction
  endclass

  // SPI controller (mode 0, MSB first) on ui[0]=SCK, ui[1]=CS_N, ui[2]=MOSI, MISO on uo[0]; pin driver.
  class chip_driver extends uvm_driver #(chip_item);
    `uvm_component_utils(chip_driver)
    virtual chip_if vif;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual chip_if)::get(this, "", "vif", vif)) `uvm_fatal("DRV", "no vif")
    endfunction
    task wait_clks(int k); repeat (k) @(negedge vif.clk); endtask
    task run_phase(uvm_phase phase);
      vif.ui_in <= 8'h02; vif.uio_in <= 0;               // CS_N high, SCK low
      @(posedge vif.clk iff vif.rst_n);
      forever begin
        chip_item it;
        seq_item_port.get_next_item(it);
        case (it.kind)
          XFER: begin
            it.rx.delete();
            @(negedge vif.clk); vif.ui_in[1] <= 0; wait_clks(it.half);
            foreach (it.tx[b]) begin
              byte unsigned r = 0;
              for (int k = 7; k >= 0; k--) begin
                vif.ui_in[2] <= it.tx[b][k];
                wait_clks(it.half);
                r = {r[6:0], vif.uo_out[0]};
                vif.ui_in[0] <= 1; wait_clks(it.half); vif.ui_in[0] <= 0;
              end
              it.rx.push_back(r);
            end
            wait_clks(it.half); vif.ui_in[1] <= 1; wait_clks(2 * it.half);
          end
          PINS: begin @(negedge vif.clk); vif.ui_in[7:3] <= it.ui_hi; vif.uio_in <= it.uio; end
          WAIT: wait_clks(it.clocks);
        endcase
        seq_item_port.item_done();
      end
    endtask
  endclass

  // ---------------- engine configuration (Config in sw/pemu/iss.py) ----------------
  class chip_cfg extends uvm_object;
    rand bit [15:0] clkdiv;
    rand bit [7:0]  wrap_top, wrap_bot, start, ev_pc;
    rand bit [1:0]  ev_src;
    rand bit        tmr_tick, rel_start;
    rand bit [3:0]  clkfrac, out_base, set_base, side_base, in_base, jmp_pin, ev_pin, pull_thresh, push_thresh;
    rand bit [4:0]  out_count;
    rand bit [2:0]  set_count, stuff_n;
    rand bit [1:0]  side_count, tx_mode;
    rand bit        side_dir, out_right, in_right, autopull, autopush, crc_on_out, crc_on_in, ev_en, ev_pol;
    rand bit        rx_nrzi, tx_diff, stuff_any, rx_sync, rx_code;
    rand bit [31:0] poly;
    rand bit [15:0] own;
    `uvm_object_utils(chip_cfg)
    function new(string name = "chip_cfg");
      super.new(name);
      wrap_top = 63;
    endfunction
    // the random-program configuration of tb/05_chip test_four_engines_random
    constraint c_rand {
      out_count inside {[0:16]}; set_count inside {[0:5]}; side_count inside {[0:2]};
      clkdiv inside {0, 1, 3}; clkfrac == 0;
      poly inside {32'hA001, 32'hEDB88320, 32'h14};
      wrap_bot inside {[0:20]}; wrap_top >= wrap_bot + 4; wrap_top <= wrap_bot + 40;
      side_dir == 0; crc_on_in == 0; tx_mode == 0; tx_diff == 0; stuff_n == 0; stuff_any == 0;
      rx_sync == 0; rx_code == 0; rx_nrzi == 0;
    }
    function void regs(output bit [15:0] r[11], output bit [15:0] ev);
      r[0] = clkdiv;
      r[1] = {wrap_top, wrap_bot};
      r[2] = {1'b0, tmr_tick, 2'b0, clkfrac, start};
      r[3] = {5'b0, rel_start, 1'b0, out_count, out_base};
      r[4] = {rx_code, rx_sync, stuff_any, stuff_n, tx_diff, tx_mode, 1'b0, set_count, set_base};
      r[5] = {8'b0, rx_nrzi, side_dir, side_count, side_base};
      r[6] = {8'b0, jmp_pin, in_base};
      r[7] = {2'b0, crc_on_in, crc_on_out, push_thresh, pull_thresh, autopush, autopull, in_right, out_right};
      r[8] = own;
      r[9] = poly[15:0];
      r[10] = poly[31:16];
      ev = {ev_en, ev_pol, ev_src, ev_pin, ev_pc};
    endfunction
  endclass

  // ---------------- chip API used by the tests (the host driver of tb/common/chip.py) ----------------
  class chip_api;
    uvm_sequencer #(chip_item) sqr;
    virtual chip_if vif;
    bit [3:0] enabled;
    int half;
    function new(); half = 4; endfunction

    task xfer(byte unsigned tx[$], ref byte unsigned rx[$]);
      chip_item it = chip_item::type_id::create("it");
      it.kind = XFER; it.tx = tx; it.half = half;
      it.set_sequencer(sqr);
      sqr.execute_item(it);
      rx = it.rx;
    endtask
    task wr(int addr, bit [15:0] vals[$]);
      byte unsigned tx[$], rx[$];
      tx.push_back(8'h10); tx.push_back(8'(addr));
      foreach (vals[k]) begin tx.push_back(vals[k][15:8]); tx.push_back(vals[k][7:0]); end
      xfer(tx, rx);
    endtask
    task wr1(int addr, bit [15:0] v); bit [15:0] q[$]; q.push_back(v); wr(addr, q); endtask
    task rd(int addr, int n, output bit [15:0] vals[$]);
      byte unsigned tx[$], rx[$];
      tx.push_back(8'h20); tx.push_back(8'(addr));
      repeat (2 * n) tx.push_back(0);
      xfer(tx, rx);
      vals.delete();
      for (int k = 0; k < n; k++) vals.push_back({rx[2 + 2 * k], rx[3 + 2 * k]});
    endtask
    task rd1(int addr, output bit [15:0] v); bit [15:0] q[$]; rd(addr, 1, q); v = q[0]; endtask
    task write_imem(int addr, bit [15:0] words[$]);
      byte unsigned tx[$], rx[$];
      tx.push_back(8'h50 | 8'((addr >> 6) & 3)); tx.push_back(8'(((addr >> 2) & 192) | (addr & 63)));
      foreach (words[k]) begin tx.push_back(words[k][15:8]); tx.push_back(words[k][7:0]); end
      xfer(tx, rx);
    endtask
    task read_imem(int addr, int n, output bit [15:0] vals[$]);
      byte unsigned tx[$], rx[$];
      tx.push_back(8'h60 | 8'((addr >> 6) & 3)); tx.push_back(8'(((addr >> 2) & 192) | (addr & 63)));
      repeat (2 * n) tx.push_back(0);
      xfer(tx, rx);
      vals.delete();
      for (int k = 0; k < n; k++) vals.push_back({rx[2 + 2 * k], rx[3 + 2 * k]});
    endtask
    task push(int eng, bit [15:0] words[$]);
      byte unsigned tx[$], rx[$];
      tx.push_back(8'h30 | eng);
      foreach (words[k]) begin tx.push_back(words[k][15:8]); tx.push_back(words[k][7:0]); end
      xfer(tx, rx);
    endtask
    task pop(int eng, int n, output bit [15:0] vals[$]);
      byte unsigned tx[$], rx[$];
      tx.push_back(8'h40 | eng);
      repeat (2 * n) tx.push_back(0);
      xfer(tx, rx);
      vals.delete();
      for (int k = 0; k < n; k++) vals.push_back({rx[1 + 2 * k], rx[2 + 2 * k]});
    endtask
    task wait_clocks(int n);
      chip_item it = chip_item::type_id::create("it");
      it.kind = WAIT; it.clocks = n;
      it.set_sequencer(sqr);
      sqr.execute_item(it);
    endtask
    task set_pins(bit [4:0] ui_hi, bit [7:0] uio);
      chip_item it = chip_item::type_id::create("it");
      it.kind = PINS; it.ui_hi = ui_hi; it.uio = uio;
      it.set_sequencer(sqr);
      sqr.execute_item(it);
    endtask
    task config_eng(int e, chip_cfg c);
      bit [15:0] r[11], ev; bit [15:0] q[$];
      c.regs(r, ev);
      foreach (r[k]) q.push_back(r[k]);
      wr(eng_base(e), q);
      wr1(eng_base(e) + 14, ev);
    endtask
    task start(bit [3:0] mask);
      wr1(REG_CMD, {8'b0, mask, mask});
      enabled |= mask;
      wr1(REG_CTRL, {12'b0, enabled});
    endtask
    task stop(bit [3:0] mask);
      enabled &= ~mask;
      wr1(REG_CTRL, {12'b0, enabled});
    endtask
    // Assemble with the project's assembler (through the DPI bridge), load at the program's origin,
    // and configure: wrap, side count and start come from the program, as in chip.py load().
    task load(int e, string src, chip_cfg c, bit [15:0] own, bit [15:0] clkdiv = 0);
      bit [15:0] words[$];
      int n, origin;
      void'(py_exec($sformatf("_w, _p = asm(%s)", pyq(src))));
      n = int'(py_eval_int("len(_p.words)"));
      origin = int'(py_eval_int("_p.origin"));
      for (int k = 0; k < n; k++) words.push_back(16'(py_eval_int($sformatf("_p.words[%0d]", k))));
      c.wrap_bot = 8'(py_eval_int("_p.wrap_bottom"));
      c.wrap_top = 8'(py_eval_int("_p.wrap_top"));
      c.side_count = 2'(py_eval_int("_p.side_count"));
      c.start = 8'(origin);
      c.clkdiv = clkdiv;
      c.own = own;
      stop(4'b1 << e);
      write_imem((e << 8) | origin, words);
      config_eng(e, c);
    endtask
    function int label(string l); return int'(py_eval_int($sformatf("_p.labels['%s']", l))); endfunction
    static function string pyq(string s);
      string o = "'''";
      foreach (s[i]) if (s[i] == "\\") o = {o, "\\\\"}; else o = {o, s.substr(i, i)};
      return {o, "'''"};
    endfunction
    task status(output bit [15:0] st); rd1(REG_STATUS, st); endtask
  endclass

  class chip_env extends uvm_env;
    `uvm_component_utils(chip_env)
    uvm_sequencer #(chip_item) sqr;
    chip_driver drv;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      sqr = uvm_sequencer#(chip_item)::type_id::create("sqr", this);
      drv = chip_driver::type_id::create("drv", this);
      if (chip_globals::cov == null) begin
        chip_globals::cov = new("chip");
        foreach (BINS[i]) chip_globals::cov.add_bin(BINS[i]);
      end
    endfunction
    function void connect_phase(uvm_phase phase); drv.seq_item_port.connect(sqr.seq_item_export); endfunction
    static string BINS[] = '{
      // the 19 bins of tb/05_chip
      "reg_reset_values", "reg_rw_all", "imem_readback", "imem_blocked_while_running", "four_engines_run",
      "pin_priority", "uio_oe_follows_dir", "unowned_pin_input", "host_irq_set", "host_irq_clear", "engine_irq",
      "cmd_restart", "cmd_fifo_clear", "host_err_set", "host_err_clear", "status_bits", "uart_out_pin",
      "uo_pin_driven", "random_programs",
      // added by the UVM bench
      "imem_write_refused_every_engine", "imem_read_refused_running", "fifo_overflow_through_pins",
      "fifo_underflow_through_pins", "status_tx_full_every_engine", "restart_mid_byte", "restart_clears_fifo",
      "pbuf_lent_and_used", "pbuf_host_access_while_lent", "pbuf_owner_reenabled_after_lending",
      "observer_saw_mem_ops", "id_read_only", "crc_x_read_only"};
    function void report_phase(uvm_phase phase);
      `uvm_info("OBS", $sformatf("observer clocks=%0d checks=%0d mismatches=%0d", chip_globals::obs_cycles,
                                 chip_globals::obs_checks, chip_globals::obs_errors), UVM_LOW)
      `uvm_info("COV", $sformatf("functional coverage = %0.1f%%%s", chip_globals::cov.percent(), chip_globals::cov.report()), UVM_LOW)
    endfunction
  endclass

  // ---------------- tests ----------------
  class chip_base_test extends uvm_test;
    `uvm_component_utils(chip_base_test)
    chip_env env;
    chip_api c;
    int n_err;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase); env = chip_env::type_id::create("env", this); endfunction
    function void hit(string b, bit cond = 1); if (cond) chip_globals::cov.sample(b); endfunction
    function void check(string what, longint got, longint exp);
      if (got !== exp) begin n_err++; `uvm_error("CHK", $sformatf("%s: got %0h expected %0h", what, got, exp)) end
    endfunction
    virtual task body(); endtask
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      c = new();
      c.sqr = env.sqr;
      if (!uvm_config_db#(virtual chip_if)::get(this, "", "vif", c.vif)) `uvm_fatal("TEST", "no vif")
      c.wait_clocks(4);
      body();
      c.wait_clocks(20);
      phase.drop_objection(this);
    endtask
  endclass

  class chip_registers_test extends chip_base_test;
    `uvm_component_utils(chip_registers_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task body();
      bit [15:0] q[$], v, vals[$], ev_got;
      bit [15:0] MASKS[11] = '{16'hFFFF, 16'hFFFF, 16'h4FFF, 16'h07FF, 16'hFFFF, 16'h00FF, 16'h00FF, 16'h3FFF, 16'hFFFF, 16'hFFFF, 16'hFFFF};
      bit [15:0] RESET[11] = '{16'h0000, 16'h3F00, 0, 0, 0, 0, 0, 0, 0, 0, 0};
      c.rd1(REG_ID, v); check("ID", v, 16'h5045);
      c.rd1(REG_CTRL, v); check("CTRL reset", v, 0);
      c.rd1(REG_IRQ, v); check("IRQ reset", v, 0);
      for (int e = 0; e < 4; e++) begin
        c.rd(eng_base(e), 11, q);
        foreach (RESET[k]) check($sformatf("engine %0d reg %0d reset", e, k), q[k], RESET[k]);
      end
      hit("reg_reset_values");
      for (int e = 0; e < 4; e++) begin
        vals.delete();
        repeat (11) vals.push_back(16'($urandom));
        c.wr(eng_base(e), vals);
        c.rd(eng_base(e), 11, q);
        foreach (MASKS[k]) check($sformatf("engine %0d reg %0d rw", e, k), q[k], vals[k] & MASKS[k]);
        q.delete(); q.push_back(16'hFFFF); q.push_back(16'hFFFF); q.push_back(16'hFFFF);
        c.wr(eng_base(e) + 11, q);
        c.rd(eng_base(e) + 11, 3, q);
        foreach (q[k]) check($sformatf("engine %0d crc/x read-only %0d", e, k), q[k], 0);
        v = 16'($urandom);
        c.wr1(eng_base(e) + 14, v);
        c.rd1(eng_base(e) + 14, ev_got);
        check($sformatf("engine %0d EVCFG", e), ev_got, v);
      end
      hit("reg_rw_all"); hit("crc_x_read_only");
      c.wr1(REG_ID, 0);
      c.rd1(REG_ID, v); check("ID read-only", v, 16'h5045);
      hit("id_read_only");
    endtask
  endclass

  class chip_imem_test extends chip_base_test;
    `uvm_component_utils(chip_imem_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task body();
      bit [15:0] words[$], q[$], st;
      repeat (1024) words.push_back(16'($urandom));
      c.write_imem(0, words);
      c.read_imem(0, 1024, q);
      foreach (words[k]) check($sformatf("imem readback %0d", k), q[k], words[k]);
      hit("imem_readback");
      // every engine: a write to a running engine's memory is refused and flagged
      for (int e = 0; e < 4; e++) begin
        bit [15:0] one[$];
        c.wr1(REG_CTRL, 16'(1 << e));
        one.push_back(16'hFFFF);
        c.write_imem(e << 8, one);
        c.status(st);
        check($sformatf("HOST_ERR after write to running engine %0d", e), st[12], 1);
        c.wr1(REG_CMD, 16'h100);
        c.read_imem(e << 8, 1, q);                         // a read of a running engine is refused too
        c.status(st);
        check($sformatf("HOST_ERR after read of running engine %0d", e), st[12], 1);
        c.wr1(REG_CMD, 16'h100);
        c.wr1(REG_CTRL, 0);
        c.read_imem(e << 8, 1, q);
        check($sformatf("refused write left engine %0d memory unchanged", e), q[0], words[256 * e]);
      end
      hit("imem_blocked_while_running"); hit("imem_write_refused_every_engine"); hit("imem_read_refused_running");
    endtask
  endclass

  class chip_uart_out_of_a_pin_test extends chip_base_test;
    `uvm_component_utils(chip_uart_out_of_a_pin_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    bit trace[$];
    bit rec_on;
    task record_uo1();
      forever begin @(posedge c.vif.clk); if (rec_on) trace.push_back(c.vif.uo_out[1]); end
    endtask
    task body();
      chip_cfg cf = new();
      bit [15:0] data[$];
      byte unsigned got[$];
      int bitw = 10, i;
      string src = {".program uart_tx\n    set pins, 1\nstart:\n    pull block\n    set pins, 0\n    ldi x, 7\nbit:\n",
                    "    out pins, 1\n    jmp x-- bit\n    set pins, 1\n    jmp start\n"};
      cf.out_base = 9; cf.set_base = 9; cf.set_count = 1; cf.out_right = 1;
      c.load(0, src, cf, 16'h0200, 4);
      c.start(4'b0001);
      fork record_uo1(); join_none
      rec_on = 1;
      data.push_back(8'h48); data.push_back(8'h69); data.push_back(8'h21);
      c.push(0, data);
      c.wait_clocks(400);
      rec_on = 0;
      i = 0;
      while (i < int'(trace.size()) - 10 * bitw) begin
        if (trace[i] == 1 && trace[i + 1] == 0) begin
          int s = i + 1; byte unsigned v = 0;
          for (int k = 0; k < 8; k++) v[k] = trace[s + bitw * (k + 1) + bitw / 2];
          check("stop bit", trace[s + 9 * bitw + bitw / 2], 1);
          got.push_back(v);
          i = s + 9 * bitw;
        end
        i++;
      end
      check("byte count on uo[1]", got.size(), 3);
      foreach (got[k]) check($sformatf("byte %0d on uo[1]", k), got[k], data[k]);
      hit("uart_out_pin", got.size() == 3 && got[0] == 8'h48 && got[1] == 8'h69 && got[2] == 8'h21);
      hit("uo_pin_driven");
    endtask
  endclass

  class chip_ownership_and_oe_test extends chip_base_test;
    `uvm_component_utils(chip_ownership_and_oe_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task body();
      // shared pins combine as on an open-drain wire: low wins, a released pin is left to the others
      int DIRS[4] = '{7, 5, 0, 2}, VALS[4] = '{15, 10, 0, 1};
      for (int e = 0; e < 4; e++) begin
        chip_cfg cf = new();
        cf.set_base = 0; cf.set_count = 4;
        c.load(e, $sformatf(".origin %0d\nset pindirs, %0d\nset pins, %0d\nend: jmp end\n", 70 * e, DIRS[e], VALS[e]),
               cf, e < 3 ? 16'h000F : 16'h0003);
      end
      c.start(4'b1111);
      c.wait_clocks(20);
      check("uio_out driven pins", c.vif.uio_out & 8'h07, 0);
      check("uio_oe pins 0-3", c.vif.uio_oe & 8'h0F, 7);
      check("uio_oe unowned pins 4-7", c.vif.uio_oe & 8'hF0, 0);
      c.stop(4'b0010);
      c.wr1(eng_base(1) + 8, 0);                          // without engine 1, pins 0 and 2 go high
      check("uio_out without engine 1", c.vif.uio_out & 8'h07, 5);
      for (int e = 0; e < 2; e++) begin                   // dedicated outputs: uo[3:1] = pins 11-9, every owner counts
        chip_cfg cf = new();
        cf.set_base = 9; cf.set_count = 3;
        c.load(e, $sformatf("set pins, %0d\nend: jmp end\n", e == 0 ? 3 : 6), cf, 16'h0E00);
      end
      c.start(4'b0011);
      c.wait_clocks(20);
      check("uo[3:1], two owners", (c.vif.uo_out >> 1) & 8'h07, 2);
      hit("pin_priority"); hit("uio_oe_follows_dir"); hit("unowned_pin_input");
    endtask
  endclass

  class chip_control_test extends chip_base_test;
    `uvm_component_utils(chip_control_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task body();
      chip_cfg cf = new();
      bit [15:0] v, st, q[$], w[$];
      c.wr1(REG_IRQ, 16'hA500); c.rd1(REG_IRQ, v); check("host irq set", v, 8'hA5); hit("host_irq_set");
      c.wr1(REG_IRQ, 16'h0021); c.rd1(REG_IRQ, v); check("host irq clear", v, 8'h84); hit("host_irq_clear");
      c.load(1, "irq set 1\nin pins, 4\npush\nend: jmp end\n", cf, 0);
      w.push_back(1); w.push_back(2); w.push_back(3); w.push_back(4);
      c.push(1, w);
      c.status(st); check("STATUS tx full eng1", st[1], 1);
      c.start(4'b0010); hit("cmd_restart"); hit("cmd_fifo_clear");
      c.wait_clocks(20);
      c.rd1(REG_IRQ, v); check("engine irq", v & 2, 2); hit("engine_irq");
      c.status(st); check("STATUS after clear: tx not full", st[1], 0); check("STATUS rx not empty", st[5], 1); hit("status_bits");
      c.pop(1, 2, q);
      c.status(st); check("HOST_ERR set", st[12], 1); hit("host_err_set");
      c.wr1(REG_CMD, 16'h100);
      c.status(st); check("HOST_ERR cleared", st[12], 0); hit("host_err_clear");
    endtask
  endclass

  // FIFO overflow and underflow through the pins, on every engine, and the STATUS bits.
  class chip_host_error_test extends chip_base_test;
    `uvm_component_utils(chip_host_error_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task body();
      bit [15:0] st, q[$], w[$];
      for (int e = 0; e < 4; e++) begin
        w.delete(); repeat (5) w.push_back(16'($urandom));
        c.push(e, w);                                      // engines stopped: the 5th word overflows
        c.status(st);
        check($sformatf("STATUS tx full eng%0d", e), st[e], 1);
        check($sformatf("HOST_ERR after overflow eng%0d", e), st[12], 1);
        c.wr1(REG_CMD, 16'h100);
        c.pop(e, 1, q);                                    // RX FIFO empty: underflow, reads 0
        check($sformatf("pop of empty FIFO eng%0d reads 0", e), q[0], 0);
        c.status(st);
        check($sformatf("HOST_ERR after underflow eng%0d", e), st[12], 1);
        c.wr1(REG_CMD, 16'h100 | (16'h10 << e));           // clear HOST_ERR and the FIFOs
        c.status(st);
        check($sformatf("TX not full after clear eng%0d", e), st[e], 0);
      end
      hit("fifo_overflow_through_pins"); hit("fifo_underflow_through_pins"); hit("status_tx_full_every_engine");
    endtask
  endclass

  // Restart during activity: an engine sending UART bytes is restarted in the middle of a byte.
  class chip_restart_test extends chip_base_test;
    `uvm_component_utils(chip_restart_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task body();
      chip_cfg cf = new();
      bit [15:0] w[$], st;
      string src = {"    set pins, 1\nstart:\n    pull block\n    set pins, 0\n    ldi x, 7\nbit:\n",
                    "    out pins, 1\n    jmp x-- bit\n    set pins, 1\n    jmp start\n"};
      cf.out_base = 9; cf.set_base = 9; cf.set_count = 1; cf.out_right = 1;
      c.load(0, src, cf, 16'h0200, 4);
      c.start(4'b0001);
      w.push_back(8'h55); w.push_back(8'hAA); w.push_back(8'h0F); w.push_back(8'hF0);
      c.push(0, w);
      c.wait_clocks(37);                                   // inside the first byte
      c.wr1(REG_CMD, 16'h0001);                           // restart only: FIFO kept
      hit("restart_mid_byte");
      c.wait_clocks(300);
      c.wr1(REG_CMD, 16'h0011);                           // restart and clear
      c.status(st);
      check("TX FIFO not full after restart with clear", st[0], 0);
      hit("restart_clears_fifo");
      c.wait_clocks(50);
    endtask
  endclass

  // Packet buffer: engine 0 borrows engine 1's memory, the host reads that memory while it is lent,
  // and engine 1 runs its own program after the lending stops. The observer checks every clock.
  class chip_pbuf_test extends chip_base_test;
    `uvm_component_utils(chip_pbuf_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task body();
      chip_cfg cf0 = new(), cf1 = new();
      bit [15:0] w[$], q[$], fill[$];
      string src0 = {"    pull block\n    mov isr, osr\n    mem seek 5\n    mem write\n    pull block\n",
                     "    mov isr, osr\n    mem write\n    mem seek 5\n    mem read\n    mov isr, osr\n    push\n",
                     "    mem read\n    mov isr, osr\n    push\n    mem tell\n    mov isr, x\n    push\nend: jmp end\n"};
      repeat (64) fill.push_back(16'h1111);
      c.write_imem(1 << 8, fill);                         // engine 1's memory, engine 1 stopped
      cf0.clkdiv = 0;
      c.load(0, src0, cf0, 0, 0);
      c.start(4'b0001);
      w.push_back(16'hBEEF); c.push(0, w);
      c.wait_clocks(40);
      c.read_imem((1 << 8) | 5, 1, q);                     // host access while the memory is lent
      check("host reads the buffer word written by engine 0", q[0], 16'hBEEF);
      hit("pbuf_host_access_while_lent");
      w.delete(); w.push_back(16'hCAFE); c.push(0, w);
      c.wait_clocks(80);
      c.pop(0, 3, q);
      check("buffer word 5 read back by engine 0", q[0], 16'hBEEF);
      check("buffer word 6 read back by engine 0", q[1], 16'hCAFE);
      check("MEM TELL after the second read", q[2], 7);
      hit("pbuf_lent_and_used", q[0] == 16'hBEEF && q[1] == 16'hCAFE);
      // engine 1 now runs its own program from its memory (the refetch after lending)
      c.stop(4'b0001);
      cf1.set_base = 4; cf1.set_count = 1;
      c.load(1, "set pins, 1\nset pins, 0\nend: jmp end\n", cf1, 16'h0010, 0);
      c.start(4'b0010);
      c.wait_clocks(20);
      hit("pbuf_owner_reenabled_after_lending");
      hit("observer_saw_mem_ops", chip_globals::mem_ops > 0);
    endtask
  endclass

  // Four engines run random programs at once while the host pushes, pops, toggles pins and IRQ flags.
  class chip_four_engines_random_test extends chip_base_test;
    `uvm_component_utils(chip_four_engines_random_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function bit [15:0] random_word();
      int op, arg;
      int r = $urandom_range(0, 80);                     // weights below sum to 81
      int SEL[3] = '{0, 1, 3};
      int W[16] = '{10, 4, 8, 8, 6, 8, 4, 8, 6, 2, 1, 4, 2, 6, 3, 1};
      op = 0;
      for (int k = 0, acc = 0; k < 16; k++) begin acc += W[k]; if (r < acc) begin op = k; break; end end
      if (op == 1) arg = ($urandom_range(0, 1) << 8) | (SEL[$urandom_range(0, 2)] << 6) | $urandom_range(0, 15);
      else if (op == 6) arg = ($urandom_range(0, 1) << 6) | $urandom_range(0, 7);
      else if (op == 11) arg = 256 | $urandom_range(0, 255);   // the engine's own memory
      else arg = $urandom_range(0, 511);
      return 16'((op << 12) | ($urandom_range(0, 7) << 9) | arg);
    endfunction
    task body();
      bit [15:0] words[$], q[$], w[$];
      repeat (1024) words.push_back(random_word());
      c.write_imem(0, words);
      for (int rnd = 0; rnd < 3; rnd++) begin
        int page = 64 * $urandom_range(0, 3);
        for (int e = 0; e < 4; e++) begin
          words.delete();
          repeat (64) words.push_back(random_word());
          c.write_imem((e << 8) | page, words);
        end
        for (int e = 0; e < 4; e++) begin
          chip_cfg cf = new();
          if (!cf.randomize()) `uvm_fatal("TEST", "randomize failed")
          cf.start = 8'(page + $urandom_range(0, 63));
          cf.wrap_bot += 8'(page); cf.wrap_top += 8'(page);
          c.config_eng(e, cf);
        end
        c.start(4'b1111);
        repeat (30) begin
          case ($urandom_range(0, 4))
            0: begin w.delete(); w.push_back(16'($urandom)); c.push($urandom_range(0, 3), w); end
            1: c.pop($urandom_range(0, 3), 1, q);
            2: begin c.set_pins(5'($urandom), 8'($urandom)); c.wait_clocks($urandom_range(1, 20)); end
            3: c.wr1(REG_IRQ, 16'($urandom));
            default: c.wait_clocks($urandom_range(5, 50));
          endcase
        end
        c.stop(4'b1111);
      end
      hit("four_engines_run"); hit("random_programs");
    endtask
  endclass
endpackage
