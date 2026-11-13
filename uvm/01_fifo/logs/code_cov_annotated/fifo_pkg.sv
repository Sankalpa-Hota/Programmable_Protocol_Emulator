//      // verilator_coverage annotation
        package fifo_pkg;
          import uvm_pkg::*;
          `include "uvm_macros.svh"
          `include "pemu_coverage.sv"
        
%000000   typedef enum {IDLE, PUSH, POP, PUSHPOP, CLEAR, CLEAR_PUSH, CLEAR_PUSHPOP} fifo_op_e;
        
          // One clock of stimulus.
%000000   class fifo_item extends uvm_sequence_item;
            rand fifo_op_e  op;
            rand bit [15:0] data;
~007704     `uvm_object_utils(fifo_item)
~007704     function new(string name = "fifo_item"); super.new(name); endfunction
%000000     function string convert2string(); return $sformatf("%s %h", op.name(), data); endfunction
          endclass
        
          // What the monitor saw at one clock edge: the inputs and the outputs just before the edge.
          class fifo_obs extends uvm_sequence_item;
            bit clear, push, pop, full, empty;
            bit [15:0] din, dout;
%000000     `uvm_object_utils(fifo_obs)
~007734     function new(string name = "fifo_obs"); super.new(name); endfunction
          endclass
        
          // ---------------- sequences ----------------
          class fifo_rand_seq extends uvm_sequence #(fifo_item);
 000006     int n = 400;
~000006     `uvm_object_utils(fifo_rand_seq)
~000006     function new(string name = "fifo_rand_seq"); super.new(name); endfunction
 000006     task body();
 007200       repeat (n) begin
 007200         fifo_item it = fifo_item::type_id::create("it");
 007200         start_item(it);
~007200         if (!it.randomize() with { op dist {IDLE := 10, PUSH := 35, POP := 30, PUSHPOP := 20, CLEAR := 2, CLEAR_PUSH := 1, CLEAR_PUSHPOP := 1}; })
%000000           `uvm_fatal("SEQ", "randomize failed")
 007200         finish_item(it);
              end
            endtask
          endclass
        
          // Error traffic: fill past full (overflow), drain past empty (underflow), clear in the middle.
          class fifo_error_seq extends uvm_sequence #(fifo_item);
~000003     `uvm_object_utils(fifo_error_seq)
~000003     function new(string name = "fifo_error_seq"); super.new(name); endfunction
            // argument name differs from the item field, so the inline constraint needs no local::
 000198     task send(fifo_op_e want_op, int k);
 000504       repeat (k) begin
 000504         fifo_item it = fifo_item::type_id::create("it");
 000504         start_item(it);
~000504         if (!it.randomize() with { op == want_op; }) `uvm_fatal("SEQ", "randomize failed")
 000504         finish_item(it);
              end
            endtask
 000003     task body();
 000018       repeat (6) begin
 000018         send(PUSH, 7);       // 3 pushes past full are dropped
 000018         send(PUSHPOP, 3);    // push and pop together while full
 000018         send(POP, 7);        // 3 pops past empty
 000018         send(PUSHPOP, 2);    // push and pop together while empty
 000018         send(PUSH, 2);
 000018         send(CLEAR, 1);      // clear with data inside
 000018         send(POP, 1);
 000018         send(PUSH, 2);
 000018         send(CLEAR_PUSH, 1); // clear and push in the same clock: clear wins, the word is not stored
 000018         send(PUSH, 1);
 000018         send(CLEAR_PUSHPOP, 1);
              end
            endtask
          endclass
        
          // ---------------- driver and monitor ----------------
          class fifo_driver extends uvm_driver #(fifo_item);
~000006     `uvm_component_utils(fifo_driver)
            virtual fifo_if vif;
 000006     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000006     function void build_phase(uvm_phase phase);
~000006       if (!uvm_config_db#(virtual fifo_if)::get(this, "", "vif", vif)) `uvm_fatal("DRV", "no vif")
            endfunction
%000000     task run_phase(uvm_phase phase);
%000000       vif.clear <= 0; vif.push <= 0; vif.pop <= 0; vif.din <= 0;
%000000       @(posedge vif.clk iff vif.rst_n);
 007704       forever begin
 007704         fifo_item it;
 007704         seq_item_port.get_next_item(it);
 007704         @(negedge vif.clk);
 007704         vif.clear <= (it.op == CLEAR || it.op == CLEAR_PUSH || it.op == CLEAR_PUSHPOP);
 007704         vif.push  <= (it.op == PUSH || it.op == PUSHPOP || it.op == CLEAR_PUSH || it.op == CLEAR_PUSHPOP);
 007704         vif.pop   <= (it.op == POP  || it.op == PUSHPOP || it.op == CLEAR_PUSHPOP);
 007704         vif.din   <= it.data;
 007704         seq_item_port.item_done();
              end
            endtask
          endclass
        
          class fifo_monitor extends uvm_monitor;
~000006     `uvm_component_utils(fifo_monitor)
            virtual fifo_if vif;
            uvm_analysis_port #(fifo_obs) ap;
 000006     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000006     function void build_phase(uvm_phase phase);
 000006       ap = new("ap", this);
~000006       if (!uvm_config_db#(virtual fifo_if)::get(this, "", "vif", vif)) `uvm_fatal("MON", "no vif")
            endfunction
%000000     task run_phase(uvm_phase phase);
 007764       forever begin
 007764         @(posedge vif.clk);
 007734         if (vif.rst_n) begin
 007734           fifo_obs o = fifo_obs::type_id::create("o");
 007734           o.clear = vif.clear; o.push = vif.push; o.pop = vif.pop; o.din = vif.din;
 007734           o.full = vif.full; o.empty = vif.empty; o.dout = vif.dout;
 007734           ap.write(o);
                end
              end
            endtask
          endclass
        
          // ---------------- scoreboard with the reference model ----------------
          // The model is a queue: at every clock it checks full, empty and the head word, then applies
          // clear (wins), the push (dropped when full) and the pop (ignored when empty).
          class fifo_scoreboard extends uvm_subscriber #(fifo_obs);
~000006     `uvm_component_utils(fifo_scoreboard)
            bit [15:0] q[$];
            int n_checks, n_err;
            pemu_coverage cov;
 000006     function new(string name, uvm_component parent);
 000006       super.new(name, parent);
 000006       cov = new("fifo");
 000006       cov.add_bin("push_ok"); cov.add_bin("push_dropped_full"); cov.add_bin("pop_ok");
 000006       cov.add_bin("pop_ignored_empty"); cov.add_bin("push_pop_same_clock"); cov.add_bin("push_pop_while_full");
 000006       cov.add_bin("push_pop_while_empty"); cov.add_bin("clear_with_data"); cov.add_bin("clear_when_empty");
 000030       for (int l = 0; l <= 4; l++) cov.add_bin($sformatf("level_%0d", l));
 000006       cov.add_bin("pointer_wrap"); cov.add_bin("clear_with_push"); cov.add_bin("clear_with_push_and_pop");
            endfunction
            int pushes;
 007734     function void write(fifo_obs o);
 007734       bit m_full = (q.size() == 4), m_empty = (q.size() == 0);
 007734       n_checks++;
~007734       if (o.full !== m_full || o.empty !== m_empty) begin
%000000         n_err++;
                `uvm_error("SB", $sformatf("flags: full=%0b empty=%0b, model expects full=%0b empty=%0b (level %0d)",
%000000                                    o.full, o.empty, m_full, m_empty, q.size()))
              end
~007734       if (!m_empty && o.dout !== q[0]) begin
%000000         n_err++;
%000000         `uvm_error("SB", $sformatf("head word %h, model expects %h", o.dout, q[0]))
              end
 007734       cov.sample($sformatf("level_%0d", q.size()));
~004593       if (o.clear) begin
%000000         cov.sample(m_empty ? "clear_when_empty" : "clear_with_data");
 002063         if (o.push) cov.sample(o.pop ? "clear_with_push_and_pop" : "clear_with_push");
%000000         q.delete();
%000000         return;
              end
 003461       if (o.push && o.pop) cov.sample("push_pop_same_clock");
 004574       if (o.push && o.pop && m_full) cov.sample("push_pop_while_full");
 003897       if (o.push && o.pop && m_empty) cov.sample("push_pop_while_empty");
 002352       if (o.pop) begin
 001383         if (m_empty) cov.sample("pop_ignored_empty");
 000858         else begin void'(q.pop_front()); cov.sample("pop_ok"); end
              end
 002455       if (o.push) begin
 002376         if (m_full) cov.sample("push_dropped_full");
 002376         else begin
 002376           q.push_back(o.din); cov.sample("push_ok");
 002376           if (++pushes % 4 == 0) cov.sample("pointer_wrap");
                end
              end
            endfunction
 000006     function void report_phase(uvm_phase phase);
~000006       `uvm_info("SB", $sformatf("clocks checked=%0d mismatches=%0d", n_checks, n_err), UVM_LOW)
~000006       `uvm_info("COV", $sformatf("functional coverage = %0.1f%%%s", cov.percent(), cov.report()), UVM_LOW)
            endfunction
          endclass
        
          // ---------------- agent, environment, tests ----------------
          class fifo_env extends uvm_env;
~000006     `uvm_component_utils(fifo_env)
            uvm_sequencer #(fifo_item) sqr;
            fifo_driver drv;
            fifo_monitor mon;
            fifo_scoreboard sb;
 000006     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000006     function void build_phase(uvm_phase phase);
 000006       sqr = uvm_sequencer#(fifo_item)::type_id::create("sqr", this);
 000006       drv = fifo_driver::type_id::create("drv", this);
 000006       mon = fifo_monitor::type_id::create("mon", this);
 000006       sb  = fifo_scoreboard::type_id::create("sb", this);
            endfunction
 000006     function void connect_phase(uvm_phase phase);
 000006       drv.seq_item_port.connect(sqr.seq_item_export);
 000006       mon.ap.connect(sb.analysis_export);
            endfunction
          endclass
        
          class fifo_base_test extends uvm_test;
%000000     `uvm_component_utils(fifo_base_test)
            fifo_env env;
 000006     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000006     function void build_phase(uvm_phase phase); env = fifo_env::type_id::create("env", this); endfunction
%000000     virtual task run_seq(); endtask
 000006     task run_phase(uvm_phase phase);
 000006       phase.raise_objection(this);
 000006       run_seq();
 000006       #100;
 000006       phase.drop_objection(this);
            endtask
          endclass
        
          class fifo_rand_test extends fifo_base_test;
~000006     `uvm_component_utils(fifo_rand_test)
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     task run_seq();
 000003       fifo_rand_seq s = fifo_rand_seq::type_id::create("s");
 000003       s.n = 2000;
 000003       s.start(env.sqr);
            endtask
          endclass
        
          class fifo_error_test extends fifo_base_test;
~000006     `uvm_component_utils(fifo_error_test)
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     task run_seq();
 000003       fifo_error_seq e = fifo_error_seq::type_id::create("e");
 000003       fifo_rand_seq r = fifo_rand_seq::type_id::create("r");
 000003       e.start(env.sqr);
 000003       r.start(env.sqr);
            endtask
          endclass
        endpackage
        
