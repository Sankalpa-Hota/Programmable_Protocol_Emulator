package sync_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  `include "pemu_coverage.sv"

  class sync_item extends uvm_sequence_item;
    rand bit [15:0] d;
    rand int unsigned hold;        // clocks the value is held
    rand int unsigned offset;      // ns after the rising edge where the input changes (asynchronous to the clock)
    constraint c_hold { hold dist {1 := 30, [2:3] := 30, [4:12] := 40}; }
    constraint c_off  { offset inside {[1:19]}; }
    `uvm_object_utils(sync_item)
    function new(string name = "sync_item"); super.new(name); endfunction
  endclass

  class sync_seq extends uvm_sequence #(sync_item);
    int n = 600;
    `uvm_object_utils(sync_seq)
    function new(string name = "sync_seq"); super.new(name); endfunction
    task body();
      repeat (n) begin
        sync_item it = sync_item::type_id::create("it");
        start_item(it);
        if (!it.randomize()) `uvm_fatal("SEQ", "randomize failed")
        finish_item(it);
      end
    endtask
  endclass

  int async_changes;                 // input changes away from the falling edge

  class sync_driver extends uvm_driver #(sync_item);
    `uvm_component_utils(sync_driver)
    virtual sync_if vif;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual sync_if)::get(this, "", "vif", vif)) `uvm_fatal("DRV", "no vif")
    endfunction
    task run_phase(uvm_phase phase);
      vif.d <= 0;
      @(posedge vif.clk iff vif.rst_n);
      forever begin
        sync_item it;
        seq_item_port.get_next_item(it);
        @(posedge vif.clk);
        #(it.offset);
        vif.d <= it.d;
        if (it.offset != 10) async_changes++;
        repeat (it.hold - 1) @(posedge vif.clk);
        seq_item_port.item_done();
      end
    endtask
  endclass

  // Checks the two-flop latency (q after edge t = d captured at edge t-1), and counts pulse widths seen on the input.
  class sync_checker extends uvm_component;
    `uvm_component_utils(sync_checker)
    virtual sync_if vif;
    pemu_coverage cov;
    int n_checks, n_err;
    function new(string name, uvm_component parent);
      super.new(name, parent);
      cov = new("sync");
      cov.add_bin("rise"); cov.add_bin("fall"); cov.add_bin("pulse_1_clock"); cov.add_bin("pulse_2_3_clocks");
      cov.add_bin("steady_4_plus"); cov.add_bin("all_bits_toggle"); cov.add_bin("reset_zero"); cov.add_bin("async_change");
    endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual sync_if)::get(this, "", "vif", vif)) `uvm_fatal("CHK", "no vif")
    endfunction
    task run_phase(uvm_phase phase);
      bit [15:0] prev, cur, last, toggled;
      int run;
      // in reset both flops are cleared: the output must be 0 whatever the input does
      repeat (3) begin
        @(posedge vif.clk); #1;
        if (!vif.rst_n) begin
          n_checks++;
          if (vif.q !== 16'h0) begin n_err++; `uvm_error("CHK", $sformatf("q=%h during reset", vif.q)) end
          else cov.sample("reset_zero");
        end
      end
      @(posedge vif.clk iff vif.rst_n);
      prev = vif.d; last = vif.d;
      forever begin
        @(posedge vif.clk);
        cur = vif.d;                   // the input exactly at the edge, as the first flop sees it
        #1;
        n_checks++;
        // two flops: after edge t the output holds the input the first flop captured at edge t-1
        if (vif.q !== prev) begin
          n_err++;
          `uvm_error("CHK", $sformatf("q=%h, expected the input captured one edge earlier %h", vif.q, prev))
        end
        prev = cur;
        if (cur != last) begin
          if (|(cur & ~last)) cov.sample("rise");
          if (|(~cur & last)) cov.sample("fall");
          toggled |= cur ^ last;
          if (run == 1) cov.sample("pulse_1_clock"); else if (run <= 3) cov.sample("pulse_2_3_clocks"); else cov.sample("steady_4_plus");
          run = 1;
        end else run++;
        if (toggled == 16'hFFFF) cov.sample("all_bits_toggle");
        if (async_changes > 0) cov.sample("async_change");
        last = cur;
      end
    endtask
    function void report_phase(uvm_phase phase);
      `uvm_info("SB", $sformatf("clocks checked=%0d mismatches=%0d", n_checks, n_err), UVM_LOW)
      `uvm_info("COV", $sformatf("functional coverage = %0.1f%%%s", cov.percent(), cov.report()), UVM_LOW)
    endfunction
  endclass

  class sync_env extends uvm_env;
    `uvm_component_utils(sync_env)
    uvm_sequencer #(sync_item) sqr;
    sync_driver drv;
    sync_checker chk;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      sqr = uvm_sequencer#(sync_item)::type_id::create("sqr", this);
      drv = sync_driver::type_id::create("drv", this);
      chk = sync_checker::type_id::create("chk", this);
    endfunction
    function void connect_phase(uvm_phase phase); drv.seq_item_port.connect(sqr.seq_item_export); endfunction
  endclass

  class sync_rand_test extends uvm_test;
    `uvm_component_utils(sync_rand_test)
    sync_env env;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase); env = sync_env::type_id::create("env", this); endfunction
    task run_phase(uvm_phase phase);
      sync_seq s = sync_seq::type_id::create("s");
      phase.raise_objection(this);
      s.start(env.sqr);
      #200;
      phase.drop_objection(this);
    endtask
  endclass
endpackage
