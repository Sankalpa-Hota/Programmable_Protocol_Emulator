//      // verilator_coverage annotation
        package imem_pkg;
          import uvm_pkg::*;
          `include "uvm_macros.svh"
          `include "pemu_coverage.sv"
        
 009000   class imem_item extends uvm_sequence_item;
            rand bit [5:0]  addr;
            rand bit        ren, wen, en, en_glitch;
            rand bit [15:0] wdata;
            constraint c_mix { wen dist {1 := 30, 0 := 70}; ren dist {1 := 70, 0 := 30}; en_glitch dist {1 := 15, 0 := 85}; }
~009000     `uvm_object_utils(imem_item)
~009000     function new(string name = "imem_item"); super.new(name); endfunction
          endclass
        
          class imem_seq extends uvm_sequence #(imem_item);
 000003     int n = 3000;
~000003     `uvm_object_utils(imem_seq)
~000003     function new(string name = "imem_seq"); super.new(name); endfunction
 000003     task body();
 009000       repeat (n) begin
 009000         imem_item it = imem_item::type_id::create("it");
 009000         start_item(it);
~009000         if (!it.randomize()) `uvm_fatal("SEQ", "randomize failed")
 009000         finish_item(it);
              end
            endtask
          endclass
        
          // Drives one clock per item at the falling edge. With en_glitch the gate enable also flips for a few
          // ns while the clock is high, which a latch-based gate must ignore.
          int glitches;                      // enable glitches injected while the clock was high
        
          class imem_driver extends uvm_driver #(imem_item);
~000003     `uvm_component_utils(imem_driver)
            virtual imem_if vif;
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     function void build_phase(uvm_phase phase);
~000003       if (!uvm_config_db#(virtual imem_if)::get(this, "", "vif", vif)) `uvm_fatal("DRV", "no vif")
            endfunction
%000000     task run_phase(uvm_phase phase);
%000000       vif.addr <= 0; vif.ren <= 0; vif.wen <= 0; vif.wdata <= 0; vif.en <= 0;
%000000       @(posedge vif.clk iff vif.rst_n);
 009000       forever begin
 009000         imem_item it;
 009000         seq_item_port.get_next_item(it);
 009000         @(negedge vif.clk);
 009000         vif.addr <= it.addr; vif.ren <= it.ren; vif.wen <= it.wen; vif.wdata <= it.wdata; vif.en <= it.en;
 007642         if (it.en_glitch) glitches++;
 007642         if (it.en_glitch) fork begin
 001358           @(posedge vif.clk); #3; vif.en <= !it.en; #3; vif.en <= it.en;
                end join_none
 009000         seq_item_port.item_done();
              end
            endtask
          endclass
        
          // Checks the memory (output register loads mem[addr] on a read, the written word on a write with a
          // read, and holds otherwise) and the clock gate (one gated pulse per clock exactly when the enable
          // seen while the clock was low is 1).
          class imem_checker extends uvm_component;
~000003     `uvm_component_utils(imem_checker)
            virtual imem_if vif;
            pemu_coverage cov;
            bit [15:0] mem[64];
            bit        mem_ok[64];
            bit [15:0] q;
            bit        q_known;
            int n_checks, n_err, gpulses;
 000003     function new(string name, uvm_component parent);
 000003       super.new(name, parent);
 000003       cov = new("imem_cg");
 000003       cov.add_bin("read"); cov.add_bin("write_no_read"); cov.add_bin("write_through"); cov.add_bin("hold_no_read");
 000003       cov.add_bin("read_after_write_same_addr"); cov.add_bin("gate_open"); cov.add_bin("gate_closed");
 000003       cov.add_bin("enable_glitch_while_high_ignored"); cov.add_bin("all_addresses_written");
            endfunction
 000003     function void build_phase(uvm_phase phase);
~000003       if (!uvm_config_db#(virtual imem_if)::get(this, "", "vif", vif)) `uvm_fatal("CHK", "no vif")
            endfunction
%000000     task count_gclk();
 004565       forever begin @(posedge vif.gclk); gpulses++; end
            endtask
%000000     task run_phase(uvm_phase phase);
%000000       bit [5:0] last_waddr; bit wrote_last; int written;
%000000       fork count_gclk(); join_none
%000000       @(posedge vif.clk iff vif.rst_n);
 009027       forever begin
 009027         bit [5:0] a; bit r, w, en_low; bit [15:0] d; int pulses0;
 009027         @(negedge vif.clk); #1;
 009027         a = vif.addr; r = vif.ren; w = vif.wen; d = vif.wdata; en_low = vif.en;
 009027         pulses0 = gpulses;
 009027         @(posedge vif.clk); #9;                       // past the edge and past any enable glitch
                // clock gate
 009027         n_checks++;
~009027         if ((gpulses - pulses0) != (en_low ? 1 : 0)) begin
%000000           n_err++;
%000000           `uvm_error("CHK", $sformatf("clock gate gave %0d pulses with enable %0b", gpulses - pulses0, en_low))
                end
 009027         cov.sample(en_low ? "gate_open" : "gate_closed");
                // memory
 002692         if (w) begin
 002692           mem[a] = d; mem_ok[a] = 1;
 001860           if (r) begin q = d; q_known = 1; cov.sample("write_through"); end else cov.sample("write_no_read");
 004461         end else if (r) begin
 004461           q = mem[a]; q_known = mem_ok[a]; cov.sample("read");
 004435           if (wrote_last && last_waddr == a) cov.sample("read_after_write_same_addr");
 001874         end else cov.sample("hold_no_read");
 009027         wrote_last = w; last_waddr = a;
 008608         if (q_known) begin
 008608           n_checks++;
~008608           if (vif.rdata !== q) begin
%000000             n_err++;
%000000             `uvm_error("CHK", $sformatf("rdata %h, expected %h (addr %0d ren %0b wen %0b)", vif.rdata, q, a, r, w))
                  end
                end
 009017         if (glitches > 0) cov.sample("enable_glitch_while_high_ignored");
 577728         written = 0; foreach (mem_ok[k]) written += mem_ok[k];
 006362         if (written == 64) cov.sample("all_addresses_written");
              end
            endtask
 000003     function void report_phase(uvm_phase phase);
~000003       `uvm_info("SB", $sformatf("checks=%0d mismatches=%0d", n_checks, n_err), UVM_LOW)
~000003       `uvm_info("COV", $sformatf("functional coverage = %0.1f%%%s", cov.percent(), cov.report()), UVM_LOW)
            endfunction
          endclass
        
          class imem_env extends uvm_env;
~000003     `uvm_component_utils(imem_env)
            uvm_sequencer #(imem_item) sqr;
            imem_driver drv;
            imem_checker chk;
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     function void build_phase(uvm_phase phase);
 000003       sqr = uvm_sequencer#(imem_item)::type_id::create("sqr", this);
 000003       drv = imem_driver::type_id::create("drv", this);
 000003       chk = imem_checker::type_id::create("chk", this);
            endfunction
 000003     function void connect_phase(uvm_phase phase); drv.seq_item_port.connect(sqr.seq_item_export); endfunction
          endclass
        
          class imem_rand_test extends uvm_test;
~000006     `uvm_component_utils(imem_rand_test)
            imem_env env;
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     function void build_phase(uvm_phase phase); env = imem_env::type_id::create("env", this); endfunction
 000003     task run_phase(uvm_phase phase);
 000003       imem_seq s = imem_seq::type_id::create("s");
 000003       phase.raise_objection(this);
 000003       s.start(env.sqr);
 000003       #200;
 000003       phase.drop_objection(this);
            endtask
          endclass
        endpackage
        
