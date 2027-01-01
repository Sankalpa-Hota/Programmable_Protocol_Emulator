package eng_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  `include "pemu_py.svh"

  // Per-clock stimulus generated in SystemVerilog for test_sv_random (constrained random).
  class eng_cycle_item extends uvm_sequence_item;
    rand bit        enable, restart, fifo_clear, pins_new, tx_new, rx_pop, lend, irq_new;
    rand bit [15:0] pins, tx;
    rand bit [7:0]  irq_set, irq_clr;
    constraint c_mix {
      enable     dist {1 := 97, 0 := 3};
      restart    dist {0 := 997, 1 := 3};
      fifo_clear dist {0 := 997, 1 := 3};
      pins_new   dist {0 := 80, 1 := 20};
      tx_new     dist {0 := 70, 1 := 30};
      rx_pop     dist {0 := 70, 1 := 30};
      lend       dist {1 := 90, 0 := 10};
      irq_new    dist {0 := 95, 1 := 5};
    }
    `uvm_object_utils(eng_cycle_item)
    function new(string name = "eng_cycle_item"); super.new(name); endfunction
    function string py_dict();
      return $sformatf("dict(enable=%0d, restart=%0d, fifo_clear=%0d, pins=%s, tx=%s, rx_pop=%0d, lend=%0d, irq_set=%0d, irq_clr=%0d)",
                       enable, restart, fifo_clear, pins_new ? $sformatf("%0d", pins) : "None",
                       tx_new ? $sformatf("%0d", tx) : "None", rx_pop, lend,
                       irq_new ? irq_set : 0, irq_new ? irq_clr : 0);
    endfunction
  endclass

  class eng_cycle_seq extends uvm_sequence #(eng_cycle_item);
    `uvm_object_utils(eng_cycle_seq)
    function new(string name = "eng_cycle_seq"); super.new(name); endfunction
    task body();
      forever begin
        eng_cycle_item it = eng_cycle_item::type_id::create("it");
        start_item(it);
        if (!it.randomize()) `uvm_fatal("SEQ", "randomize failed")
        finish_item(it);
      end
    endtask
  endclass

  // Runs the selected test: each clock it resumes the Python test (which also clocks the reference model),
  // applies the inputs the test asked for, and lets the monitor return the RTL state after the edge.
  class eng_driver extends uvm_driver #(eng_cycle_item);
    `uvm_component_utils(eng_driver)
    virtual eng_if vif;
    string pytest;
    bit    sv_mode;
    bit    stepping;
    int    seed;
    int    cycles;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual eng_if)::get(this, "", "vif", vif)) `uvm_fatal("DRV", "no vif")
    endfunction
    task apply(string s);
      int v[45];
      int n;
      n = $sscanf(s, "%d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d",
                  v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8], v[9], v[10], v[11], v[12], v[13], v[14], v[15],
                  v[16], v[17], v[18], v[19], v[20], v[21], v[22], v[23], v[24], v[25], v[26], v[27], v[28], v[29],
                  v[30], v[31], v[32], v[33], v[34], v[35], v[36], v[37], v[38], v[39], v[40], v[41], v[42], v[43], v[44]);
      if (n != 45) `uvm_fatal("DRV", $sformatf("bad input line from the test (%0d values): %s", n, s))
      vif.enable = v[0]; vif.restart = v[1]; vif.fifo_clear = v[2]; vif.pins_in = v[3];
      vif.tx_push = v[4]; vif.tx_wdata = v[5]; vif.rx_pop = v[6]; vif.host_irq_set = v[7]; vif.host_irq_clr = v[8];
      vif.buf_lend = v[9]; vif.imem_we = v[10]; vif.imem_addr = v[11]; vif.imem_wdata = v[12];
      vif.clkdiv = v[13]; vif.clkfrac = v[14]; vif.wrap_top = v[15]; vif.wrap_bot = v[16]; vif.start_pc = v[17];
      vif.out_base = v[18]; vif.out_count = v[19]; vif.set_base = v[20]; vif.set_count = v[21];
      vif.side_base = v[22]; vif.side_count = v[23]; vif.side_dir = v[24]; vif.in_base = v[25]; vif.jmp_pin = v[26];
      vif.shiftcfg = v[27]; vif.poly = v[28]; vif.own = v[29]; vif.ev_en = v[30]; vif.ev_pol = v[31];
      vif.ev_pin = v[32]; vif.ev_pc = v[33]; vif.tx_mode = v[34]; vif.tx_diff = v[35]; vif.stuff_n = v[36];
      vif.stuff_any = v[37]; vif.rx_sync = v[38]; vif.rx_code = v[39]; vif.rx_nrzi = v[40]; vif.out_phase = v[41];
      vif.ev_src = v[42]; vif.tmr_tick = v[43]; vif.rel_start = v[44];
    endtask
    task run_phase(uvm_phase phase);
      int r;
      @(posedge vif.rst_n);                     // reset is released in the low half of a clock
      r = py_exec("import sys, os\nsys.path.insert(0, os.environ.get('PEMU_ROOT', '.') + '/uvm/05_engine')\nimport eng_bridge as eb\nR = eb.RUN\n");
      r = py_exec($sformatf("R.start('%s', %0d)", pytest, seed));
      forever begin
        if (sv_mode) begin
          eng_cycle_item it;
          seq_item_port.get_next_item(it);
          r = py_exec({"R.sv_item = ", it.py_dict()});
          seq_item_port.item_done();
        end
        if (py_eval_int("R.advance()") == 0) break;
        apply(py_eval_str("R.inputs()"));
        stepping = 1;
        cycles++;
        @(negedge vif.clk);
      end
      stepping = 0;
    endtask
  endclass

  // Returns the RTL state after every rising edge to the Python side (same signals as the cocotb bench).
  class eng_monitor extends uvm_monitor;
    `uvm_component_utils(eng_monitor)
    virtual eng_if vif;
    eng_driver drv;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual eng_if)::get(this, "", "vif", vif)) `uvm_fatal("MON", "no vif")
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(posedge vif.clk);
        #1;
        if (drv.stepping) begin
          int r;
          r = py_exec({"R.set_rtl('", vif.state, "')"});
        end
      end
    endtask
  endclass

  // Scoreboard: the reference model comparison runs in the bridge; this collects its verdict.
  class eng_scoreboard extends uvm_component;
    `uvm_component_utils(eng_scoreboard)
    eng_driver drv;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void report_phase(uvm_phase phase);
      int errors = py_eval_int("R.errors()");
      string msgs = py_eval_str("R.messages()");
      string one = "";
      for (int i = 0; i < msgs.len(); i++) begin
        if (msgs[i] == 8'h1f) begin `uvm_error("SB", one) one = ""; end
        else one = {one, msgs[i]};
      end
      if (one.len() > 0) `uvm_error("SB", one)
      if (errors > 0 && msgs.len() == 0) `uvm_error("SB", $sformatf("%0d mismatches", errors))
      `uvm_info("SB", $sformatf("test %s: clocks=%0d checks=%0d mismatches=%0d", drv.pytest, drv.cycles,
                                py_eval_int("R.checks()"), errors), UVM_LOW)
      `uvm_info("COV", py_eval_str("R.coverage()"), UVM_LOW)
    endfunction
  endclass

  class eng_env extends uvm_env;
    `uvm_component_utils(eng_env)
    uvm_sequencer #(eng_cycle_item) sqr;
    eng_driver drv;
    eng_monitor mon;
    eng_scoreboard sb;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      sqr = uvm_sequencer#(eng_cycle_item)::type_id::create("sqr", this);
      drv = eng_driver::type_id::create("drv", this);
      mon = eng_monitor::type_id::create("mon", this);
      sb  = eng_scoreboard::type_id::create("sb", this);
    endfunction
    function void connect_phase(uvm_phase phase);
      drv.seq_item_port.connect(sqr.seq_item_export);
      mon.drv = drv;
      sb.drv = drv;
    endfunction
  endclass

  class eng_base_test extends uvm_test;
    `uvm_component_utils(eng_base_test)
    eng_env env;
    string  pytest = "";
    bit     sv_mode = 0;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase); env = eng_env::type_id::create("env", this); endfunction
    function void connect_phase(uvm_phase phase);
      int s = 1;
      void'($value$plusargs("verilator+seed+%d", s));
      env.drv.pytest = pytest;
      env.drv.sv_mode = sv_mode;
      env.drv.seed = s;
    endfunction
    task run_phase(uvm_phase phase);
      eng_cycle_seq seq;
      phase.raise_objection(this);
      if (sv_mode) begin
        seq = eng_cycle_seq::type_id::create("seq");
        fork seq.start(env.sqr); join_none
      end
      @(posedge env.drv.vif.rst_n);
      #1;
      wait (env.drv.stepping == 1);
      wait (env.drv.stepping == 0);
      #100;
      phase.drop_objection(this);
    endtask
  endclass

`define ENG_TEST(NAME, SV) \
  class NAME extends eng_base_test; \
    `uvm_component_utils(NAME) \
    function new(string name, uvm_component parent); super.new(name, parent); pytest = `"NAME`"; sv_mode = SV; endfunction \
  endclass

  // the 19 tests of the cocotb engine bench, same names and bodies
  `ENG_TEST(test_uart_tx, 0)
  `ENG_TEST(test_jmp_and_regs, 0)
  `ENG_TEST(test_shift_justify, 0)
  `ENG_TEST(test_side_set_delay, 0)
  `ENG_TEST(test_wait_irq_timer, 0)
  `ENG_TEST(test_crc16_usb, 0)
  `ENG_TEST(test_wrap_restart_clkdiv, 0)
  `ENG_TEST(test_event_vector, 0)
  `ENG_TEST(test_osre_loop, 0)
  `ENG_TEST(test_fifo_backpressure, 0)
  `ENG_TEST(test_coder_usb_tx, 0)
  `ENG_TEST(test_coder_manchester, 0)
  `ENG_TEST(test_coder_usb_rx, 0)
  `ENG_TEST(test_coder_manchester_rx, 0)
  `ENG_TEST(test_fractional_divider, 0)
  `ENG_TEST(test_mov_counters, 0)
  `ENG_TEST(test_coder_se0, 0)
  `ENG_TEST(test_mem_buffer, 0)
  `ENG_TEST(test_random, 0)
  // new in the UVM bench
  `ENG_TEST(test_buffer_unlent, 0)
  `ENG_TEST(test_sv_random, 1)
  `ENG_TEST(test_manch_rx_rates, 0)
  `ENG_TEST(test_nrzi_rx_rates, 0)
  `ENG_TEST(test_push_full_and_drain, 0)
  `ENG_TEST(test_far_call, 0)
  `ENG_TEST(test_arithmetic, 0)
  `ENG_TEST(test_arithmetic_crc, 0)
  `ENG_TEST(test_jmp_fifo_level, 0)
  `ENG_TEST(test_own_memory, 0)
  `ENG_TEST(test_timeout, 0)
  `ENG_TEST(test_tick_from_pin, 0)
  `ENG_TEST(test_stuff_violation, 0)
endpackage
