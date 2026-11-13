//      // verilator_coverage annotation
        package sync_pkg;
          import uvm_pkg::*;
          `include "uvm_macros.svh"
          `include "pemu_coverage.sv"
        
 001800   class sync_item extends uvm_sequence_item;
            rand bit [15:0] d;
            rand int unsigned hold;        // clocks the value is held
            rand int unsigned offset;      // ns after the rising edge where the input changes (asynchronous to the clock)
            constraint c_hold { hold dist {1 := 30, [2:3] := 30, [4:12] := 40}; }
            constraint c_off  { offset inside {[1:19]}; }
~001800     `uvm_object_utils(sync_item)
~001800     function new(string name = "sync_item"); super.new(name); endfunction
          endclass
        
          class sync_seq extends uvm_sequence #(sync_item);
 000003     int n = 600;
~000003     `uvm_object_utils(sync_seq)
~000003     function new(string name = "sync_seq"); super.new(name); endfunction
 000003     task body();
 001800       repeat (n) begin
 001800         sync_item it = sync_item::type_id::create("it");
 001800         start_item(it);
~001800         if (!it.randomize()) `uvm_fatal("SEQ", "randomize failed")
 001800         finish_item(it);
              end
            endtask
          endclass
        
          int async_changes;                 // input changes away from the falling edge
        
          class sync_driver extends uvm_driver #(sync_item);
~000003     `uvm_component_utils(sync_driver)
            virtual sync_if vif;
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     function void build_phase(uvm_phase phase);
~000003       if (!uvm_config_db#(virtual sync_if)::get(this, "", "vif", vif)) `uvm_fatal("DRV", "no vif")
            endfunction
%000000     task run_phase(uvm_phase phase);
%000000       vif.d <= 0;
%000000       @(posedge vif.clk iff vif.rst_n);
 001800       forever begin
 001800         sync_item it;
 001800         seq_item_port.get_next_item(it);
 001800         @(posedge vif.clk);
 001800         #(it.offset);
 001800         vif.d <= it.d;
 001736         if (it.offset != 10) async_changes++;
 010274         repeat (it.hold - 1) @(posedge vif.clk);
 001800         seq_item_port.item_done();
              end
            endtask
          endclass
        
          // Checks the two-flop latency (q after edge t = d captured at edge t-1), and counts pulse widths seen on the input.
          class sync_checker extends uvm_component;
~000003     `uvm_component_utils(sync_checker)
            virtual sync_if vif;
            pemu_coverage cov;
            int n_checks, n_err;
 000003     function new(string name, uvm_component parent);
 000003       super.new(name, parent);
 000003       cov = new("sync");
 000003       cov.add_bin("rise"); cov.add_bin("fall"); cov.add_bin("pulse_1_clock"); cov.add_bin("pulse_2_3_clocks");
 000003       cov.add_bin("steady_4_plus"); cov.add_bin("all_bits_toggle"); cov.add_bin("reset_zero"); cov.add_bin("async_change");
            endfunction
 000003     function void build_phase(uvm_phase phase);
~000003       if (!uvm_config_db#(virtual sync_if)::get(this, "", "vif", vif)) `uvm_fatal("CHK", "no vif")
            endfunction
%000000     task run_phase(uvm_phase phase);
%000000       bit [15:0] prev, cur, last, toggled;
%000000       int run;
              // in reset both flops are cleared: the output must be 0 whatever the input does
~000009       repeat (3) begin
 000009         @(posedge vif.clk); #1;
~000009         if (!vif.rst_n) begin
 000009           n_checks++;
~000009           if (vif.q !== 16'h0) begin n_err++; `uvm_error("CHK", $sformatf("q=%h during reset", vif.q)) end
 000009           else cov.sample("reset_zero");
                end
              end
%000000       @(posedge vif.clk iff vif.rst_n);
%000000       prev = vif.d; last = vif.d;
 012102       forever begin
 012102         @(posedge vif.clk);
 012102         cur = vif.d;                   // the input exactly at the edge, as the first flop sees it
 012102         #1;
 012102         n_checks++;
                // two flops: after edge t the output holds the input the first flop captured at edge t-1
~012102         if (vif.q !== prev) begin
%000000           n_err++;
%000000           `uvm_error("CHK", $sformatf("q=%h, expected the input captured one edge earlier %h", vif.q, prev))
                end
 012102         prev = cur;
 010302         if (cur != last) begin
 001780           if (|(cur & ~last)) cov.sample("rise");
 001777           if (|(~cur & last)) cov.sample("fall");
 001800           toggled |= cur ^ last;
 001424           if (run == 1) cov.sample("pulse_1_clock"); else if (run <= 3) cov.sample("pulse_2_3_clocks"); else cov.sample("steady_4_plus");
 001800           run = 1;
 010302         end else run++;
 011991         if (toggled == 16'hFFFF) cov.sample("all_bits_toggle");
 012099         if (async_changes > 0) cov.sample("async_change");
 012102         last = cur;
              end
            endtask
 000003     function void report_phase(uvm_phase phase);
~000003       `uvm_info("SB", $sformatf("clocks checked=%0d mismatches=%0d", n_checks, n_err), UVM_LOW)
~000003       `uvm_info("COV", $sformatf("functional coverage = %0.1f%%%s", cov.percent(), cov.report()), UVM_LOW)
            endfunction
          endclass
        
          class sync_env extends uvm_env;
~000003     `uvm_component_utils(sync_env)
            uvm_sequencer #(sync_item) sqr;
            sync_driver drv;
            sync_checker chk;
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     function void build_phase(uvm_phase phase);
 000003       sqr = uvm_sequencer#(sync_item)::type_id::create("sqr", this);
 000003       drv = sync_driver::type_id::create("drv", this);
 000003       chk = sync_checker::type_id::create("chk", this);
            endfunction
 000003     function void connect_phase(uvm_phase phase); drv.seq_item_port.connect(sqr.seq_item_export); endfunction
          endclass
        
          class sync_rand_test extends uvm_test;
~000006     `uvm_component_utils(sync_rand_test)
            sync_env env;
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     function void build_phase(uvm_phase phase); env = sync_env::type_id::create("env", this); endfunction
 000003     task run_phase(uvm_phase phase);
 000003       sync_seq s = sync_seq::type_id::create("s");
 000003       phase.raise_objection(this);
 000003       s.start(env.sqr);
 000003       #200;
 000003       phase.drop_objection(this);
            endtask
          endclass
        endpackage
        
