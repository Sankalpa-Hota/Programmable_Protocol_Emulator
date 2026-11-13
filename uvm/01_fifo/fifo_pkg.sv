package fifo_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  `include "pemu_coverage.sv"

  typedef enum {IDLE, PUSH, POP, PUSHPOP, CLEAR, CLEAR_PUSH, CLEAR_PUSHPOP} fifo_op_e;

  // One clock of stimulus.
  class fifo_item extends uvm_sequence_item;
    rand fifo_op_e  op;
    rand bit [15:0] data;
    `uvm_object_utils(fifo_item)
    function new(string name = "fifo_item"); super.new(name); endfunction
    function string convert2string(); return $sformatf("%s %h", op.name(), data); endfunction
  endclass

  // What the monitor saw at one clock edge: the inputs and the outputs just before the edge.
  class fifo_obs extends uvm_sequence_item;
    bit clear, push, pop, full, empty;
    bit [15:0] din, dout;
    `uvm_object_utils(fifo_obs)
    function new(string name = "fifo_obs"); super.new(name); endfunction
  endclass

  // ---------------- sequences ----------------
  class fifo_rand_seq extends uvm_sequence #(fifo_item);
    int n = 400;
    `uvm_object_utils(fifo_rand_seq)
    function new(string name = "fifo_rand_seq"); super.new(name); endfunction
    task body();
      repeat (n) begin
        fifo_item it = fifo_item::type_id::create("it");
        start_item(it);
        if (!it.randomize() with { op dist {IDLE := 10, PUSH := 35, POP := 30, PUSHPOP := 20, CLEAR := 2, CLEAR_PUSH := 1, CLEAR_PUSHPOP := 1}; })
          `uvm_fatal("SEQ", "randomize failed")
        finish_item(it);
      end
    endtask
  endclass

  // Error traffic: fill past full (overflow), drain past empty (underflow), clear in the middle.
  class fifo_error_seq extends uvm_sequence #(fifo_item);
    `uvm_object_utils(fifo_error_seq)
    function new(string name = "fifo_error_seq"); super.new(name); endfunction
    // argument name differs from the item field, so the inline constraint needs no local::
    task send(fifo_op_e want_op, int k);
      repeat (k) begin
        fifo_item it = fifo_item::type_id::create("it");
        start_item(it);
        if (!it.randomize() with { op == want_op; }) `uvm_fatal("SEQ", "randomize failed")
        finish_item(it);
      end
    endtask
    task body();
      repeat (6) begin
        send(PUSH, 7);       // 3 pushes past full are dropped
        send(PUSHPOP, 3);    // push and pop together while full
        send(POP, 7);        // 3 pops past empty
        send(PUSHPOP, 2);    // push and pop together while empty
        send(PUSH, 2);
        send(CLEAR, 1);      // clear with data inside
        send(POP, 1);
        send(PUSH, 2);
        send(CLEAR_PUSH, 1); // clear and push in the same clock: clear wins, the word is not stored
        send(PUSH, 1);
        send(CLEAR_PUSHPOP, 1);
      end
    endtask
  endclass

  // ---------------- driver and monitor ----------------
  class fifo_driver extends uvm_driver #(fifo_item);
    `uvm_component_utils(fifo_driver)
    virtual fifo_if vif;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual fifo_if)::get(this, "", "vif", vif)) `uvm_fatal("DRV", "no vif")
    endfunction
    task run_phase(uvm_phase phase);
      vif.clear <= 0; vif.push <= 0; vif.pop <= 0; vif.din <= 0;
      @(posedge vif.clk iff vif.rst_n);
      forever begin
        fifo_item it;
        seq_item_port.get_next_item(it);
        @(negedge vif.clk);
        vif.clear <= (it.op == CLEAR || it.op == CLEAR_PUSH || it.op == CLEAR_PUSHPOP);
        vif.push  <= (it.op == PUSH || it.op == PUSHPOP || it.op == CLEAR_PUSH || it.op == CLEAR_PUSHPOP);
        vif.pop   <= (it.op == POP  || it.op == PUSHPOP || it.op == CLEAR_PUSHPOP);
        vif.din   <= it.data;
        seq_item_port.item_done();
      end
    endtask
  endclass

  class fifo_monitor extends uvm_monitor;
    `uvm_component_utils(fifo_monitor)
    virtual fifo_if vif;
    uvm_analysis_port #(fifo_obs) ap;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      ap = new("ap", this);
      if (!uvm_config_db#(virtual fifo_if)::get(this, "", "vif", vif)) `uvm_fatal("MON", "no vif")
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(posedge vif.clk);
        if (vif.rst_n) begin
          fifo_obs o = fifo_obs::type_id::create("o");
          o.clear = vif.clear; o.push = vif.push; o.pop = vif.pop; o.din = vif.din;
          o.full = vif.full; o.empty = vif.empty; o.dout = vif.dout;
          ap.write(o);
        end
      end
    endtask
  endclass

  // ---------------- scoreboard with the reference model ----------------
  // The model is a queue: at every clock it checks full, empty and the head word, then applies
  // clear (wins), the push (dropped when full) and the pop (ignored when empty).
  class fifo_scoreboard extends uvm_subscriber #(fifo_obs);
    `uvm_component_utils(fifo_scoreboard)
    bit [15:0] q[$];
    int n_checks, n_err;
    pemu_coverage cov;
    function new(string name, uvm_component parent);
      super.new(name, parent);
      cov = new("fifo");
      cov.add_bin("push_ok"); cov.add_bin("push_dropped_full"); cov.add_bin("pop_ok");
      cov.add_bin("pop_ignored_empty"); cov.add_bin("push_pop_same_clock"); cov.add_bin("push_pop_while_full");
      cov.add_bin("push_pop_while_empty"); cov.add_bin("clear_with_data"); cov.add_bin("clear_when_empty");
      for (int l = 0; l <= 4; l++) cov.add_bin($sformatf("level_%0d", l));
      cov.add_bin("pointer_wrap"); cov.add_bin("clear_with_push"); cov.add_bin("clear_with_push_and_pop");
    endfunction
    int pushes;
    function void write(fifo_obs o);
      bit m_full = (q.size() == 4), m_empty = (q.size() == 0);
      n_checks++;
      if (o.full !== m_full || o.empty !== m_empty) begin
        n_err++;
        `uvm_error("SB", $sformatf("flags: full=%0b empty=%0b, model expects full=%0b empty=%0b (level %0d)",
                                   o.full, o.empty, m_full, m_empty, q.size()))
      end
      if (!m_empty && o.dout !== q[0]) begin
        n_err++;
        `uvm_error("SB", $sformatf("head word %h, model expects %h", o.dout, q[0]))
      end
      cov.sample($sformatf("level_%0d", q.size()));
      if (o.clear) begin
        cov.sample(m_empty ? "clear_when_empty" : "clear_with_data");
        if (o.push) cov.sample(o.pop ? "clear_with_push_and_pop" : "clear_with_push");
        q.delete();
        return;
      end
      if (o.push && o.pop) cov.sample("push_pop_same_clock");
      if (o.push && o.pop && m_full) cov.sample("push_pop_while_full");
      if (o.push && o.pop && m_empty) cov.sample("push_pop_while_empty");
      if (o.pop) begin
        if (m_empty) cov.sample("pop_ignored_empty");
        else begin void'(q.pop_front()); cov.sample("pop_ok"); end
      end
      if (o.push) begin
        if (m_full) cov.sample("push_dropped_full");
        else begin
          q.push_back(o.din); cov.sample("push_ok");
          if (++pushes % 4 == 0) cov.sample("pointer_wrap");
        end
      end
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("SB", $sformatf("clocks checked=%0d mismatches=%0d", n_checks, n_err), UVM_LOW)
      `uvm_info("COV", $sformatf("functional coverage = %0.1f%%%s", cov.percent(), cov.report()), UVM_LOW)
    endfunction
  endclass

  // ---------------- agent, environment, tests ----------------
  class fifo_env extends uvm_env;
    `uvm_component_utils(fifo_env)
    uvm_sequencer #(fifo_item) sqr;
    fifo_driver drv;
    fifo_monitor mon;
    fifo_scoreboard sb;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      sqr = uvm_sequencer#(fifo_item)::type_id::create("sqr", this);
      drv = fifo_driver::type_id::create("drv", this);
      mon = fifo_monitor::type_id::create("mon", this);
      sb  = fifo_scoreboard::type_id::create("sb", this);
    endfunction
    function void connect_phase(uvm_phase phase);
      drv.seq_item_port.connect(sqr.seq_item_export);
      mon.ap.connect(sb.analysis_export);
    endfunction
  endclass

  class fifo_base_test extends uvm_test;
    `uvm_component_utils(fifo_base_test)
    fifo_env env;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase); env = fifo_env::type_id::create("env", this); endfunction
    virtual task run_seq(); endtask
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      run_seq();
      #100;
      phase.drop_objection(this);
    endtask
  endclass

  class fifo_rand_test extends fifo_base_test;
    `uvm_component_utils(fifo_rand_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task run_seq();
      fifo_rand_seq s = fifo_rand_seq::type_id::create("s");
      s.n = 2000;
      s.start(env.sqr);
    endtask
  endclass

  class fifo_error_test extends fifo_base_test;
    `uvm_component_utils(fifo_error_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task run_seq();
      fifo_error_seq e = fifo_error_seq::type_id::create("e");
      fifo_rand_seq r = fifo_rand_seq::type_id::create("r");
      e.start(env.sqr);
      r.start(env.sqr);
    endtask
  endclass
endpackage
