package imem_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  `include "pemu_coverage.sv"

  class imem_item extends uvm_sequence_item;
    rand bit [7:0]  addr;
    rand bit        ren, wen, en, en_glitch;
    rand bit [15:0] wdata;
    constraint c_mix { wen dist {1 := 30, 0 := 70}; ren dist {1 := 70, 0 := 30}; en_glitch dist {1 := 15, 0 := 85}; }
    `uvm_object_utils(imem_item)
    function new(string name = "imem_item"); super.new(name); endfunction
  endclass

  class imem_seq extends uvm_sequence #(imem_item);
    int n = 3000;
    `uvm_object_utils(imem_seq)
    function new(string name = "imem_seq"); super.new(name); endfunction
    task body();
      for (int k = 0; k < 512; k++) begin          // every address once written, then once read
        imem_item it = imem_item::type_id::create("it");
        start_item(it);
        if (!it.randomize()) `uvm_fatal("SEQ", "randomize failed")
        it.addr = k[7:0]; it.wen = k < 256; it.ren = k >= 256;
        finish_item(it);
      end
      repeat (n) begin
        imem_item it = imem_item::type_id::create("it");
        start_item(it);
        if (!it.randomize()) `uvm_fatal("SEQ", "randomize failed")
        finish_item(it);
      end
    endtask
  endclass

  // Drives one clock per item at the falling edge. With en_glitch the gate enable also flips for a few
  // ns while the clock is high, which a latch-based gate must ignore.
  int glitches;                      // enable glitches injected while the clock was high

  class imem_driver extends uvm_driver #(imem_item);
    `uvm_component_utils(imem_driver)
    virtual imem_if vif;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual imem_if)::get(this, "", "vif", vif)) `uvm_fatal("DRV", "no vif")
    endfunction
    task run_phase(uvm_phase phase);
      vif.addr <= 0; vif.ren <= 0; vif.wen <= 0; vif.wdata <= 0; vif.en <= 0;
      @(posedge vif.clk iff vif.rst_n);
      forever begin
        imem_item it;
        seq_item_port.get_next_item(it);
        @(negedge vif.clk);
        vif.addr <= it.addr; vif.ren <= it.ren; vif.wen <= it.wen; vif.wdata <= it.wdata; vif.en <= it.en;
        if (it.en_glitch) glitches++;
        if (it.en_glitch) fork begin
          @(posedge vif.clk); #3; vif.en <= !it.en; #3; vif.en <= it.en;
        end join_none
        seq_item_port.item_done();
      end
    endtask
  endclass

  // Checks the memory (output register loads mem[addr] on a read, the written word on a write with a
  // read, and holds otherwise) and the clock gate (one gated pulse per clock exactly when the enable
  // seen while the clock was low is 1).
  class imem_checker extends uvm_component;
    `uvm_component_utils(imem_checker)
    virtual imem_if vif;
    pemu_coverage cov;
    bit [15:0] mem[256];
    bit        mem_ok[256];
    bit [15:0] q;
    bit        q_known;
    int n_checks, n_err, gpulses;
    function new(string name, uvm_component parent);
      super.new(name, parent);
      cov = new("imem_cg");
      cov.add_bin("read"); cov.add_bin("write_no_read"); cov.add_bin("write_through"); cov.add_bin("hold_no_read");
      cov.add_bin("read_after_write_same_addr"); cov.add_bin("gate_open"); cov.add_bin("gate_closed");
      cov.add_bin("enable_glitch_while_high_ignored"); cov.add_bin("all_addresses_written");
    endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual imem_if)::get(this, "", "vif", vif)) `uvm_fatal("CHK", "no vif")
    endfunction
    task count_gclk();
      forever begin @(posedge vif.gclk); gpulses++; end
    endtask
    task run_phase(uvm_phase phase);
      bit [7:0] last_waddr; bit wrote_last; int written;
      fork count_gclk(); join_none
      @(posedge vif.clk iff vif.rst_n);
      forever begin
        bit [7:0] a; bit r, w, en_low; bit [15:0] d; int pulses0;
        @(negedge vif.clk); #1;
        a = vif.addr; r = vif.ren; w = vif.wen; d = vif.wdata; en_low = vif.en;
        pulses0 = gpulses;
        @(posedge vif.clk); #9;                       // past the edge and past any enable glitch
        // clock gate
        n_checks++;
        if ((gpulses - pulses0) != (en_low ? 1 : 0)) begin
          n_err++;
          `uvm_error("CHK", $sformatf("clock gate gave %0d pulses with enable %0b", gpulses - pulses0, en_low))
        end
        cov.sample(en_low ? "gate_open" : "gate_closed");
        // memory
        if (w) begin
          mem[a] = d; mem_ok[a] = 1;
          if (r) begin q = d; q_known = 1; cov.sample("write_through"); end else cov.sample("write_no_read");
        end else if (r) begin
          q = mem[a]; q_known = mem_ok[a]; cov.sample("read");
          if (wrote_last && last_waddr == a) cov.sample("read_after_write_same_addr");
        end else cov.sample("hold_no_read");
        wrote_last = w; last_waddr = a;
        if (q_known) begin
          n_checks++;
          if (vif.rdata !== q) begin
            n_err++;
            `uvm_error("CHK", $sformatf("rdata %h, expected %h (addr %0d ren %0b wen %0b)", vif.rdata, q, a, r, w))
          end
        end
        if (glitches > 0) cov.sample("enable_glitch_while_high_ignored");
        written = 0; foreach (mem_ok[k]) written += mem_ok[k];
        if (written == 256) cov.sample("all_addresses_written");
      end
    endtask
    function void report_phase(uvm_phase phase);
      `uvm_info("SB", $sformatf("checks=%0d mismatches=%0d", n_checks, n_err), UVM_LOW)
      `uvm_info("COV", $sformatf("functional coverage = %0.1f%%%s", cov.percent(), cov.report()), UVM_LOW)
    endfunction
  endclass

  class imem_env extends uvm_env;
    `uvm_component_utils(imem_env)
    uvm_sequencer #(imem_item) sqr;
    imem_driver drv;
    imem_checker chk;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      sqr = uvm_sequencer#(imem_item)::type_id::create("sqr", this);
      drv = imem_driver::type_id::create("drv", this);
      chk = imem_checker::type_id::create("chk", this);
    endfunction
    function void connect_phase(uvm_phase phase); drv.seq_item_port.connect(sqr.seq_item_export); endfunction
  endclass

  class imem_rand_test extends uvm_test;
    `uvm_component_utils(imem_rand_test)
    imem_env env;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase); env = imem_env::type_id::create("env", this); endfunction
    task run_phase(uvm_phase phase);
      imem_seq s = imem_seq::type_id::create("s");
      phase.raise_objection(this);
      s.start(env.sqr);
      #200;
      phase.drop_objection(this);
    endtask
  endclass
endpackage
