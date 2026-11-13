//      // verilator_coverage annotation
        package host_pkg;
          import uvm_pkg::*;
          `include "uvm_macros.svh"
          `include "pemu_coverage.sv"
        
          // One action: an SPI frame from the host, or an action on the engine side of a FIFO.
%000000   typedef enum {WR_REG, RD_REG, WR_IMEM, RD_IMEM, PUSH, POP, BAD_CMD, ABORT_WR, TB_DRAIN, TB_FILL} host_kind_e;
        
%000000   class host_item extends uvm_sequence_item;
            rand host_kind_e kind;
            rand bit [7:0]   addr;
            rand bit [1:0]   eng;
            rand int unsigned n;              // words
            bit [15:0]       data[];
            rand int unsigned half;           // SCK half period in clocks (4 = the fastest allowed)
            rand int unsigned abort_bits;     // ABORT_WR: CS rises after this many bits
            rand bit [3:0]   bad_hi;          // BAD_CMD: an unused command code
            byte unsigned    rx[$];           // bytes read on MISO
            constraint c_n    { n inside {[1:5]}; }
            constraint c_half { half dist {4 := 50, 5 := 20, [6:12] := 30}; }
            constraint c_bad  { bad_hi inside {4'h0, [4'h7:4'hF]}; }
            constraint c_abort { abort_bits inside {[3:47]}; }
~001392     `uvm_object_utils(host_item)
~001392     function new(string name = "host_item"); super.new(name); endfunction
            // the simulator does not size a dynamic array from a constraint, so the words are made here
 001392     function void post_randomize();
 001392       data = new[n];
~004119       foreach (data[k]) data[k] = 16'($urandom);
            endfunction
%000000     function string convert2string(); return $sformatf("%s addr=%02h eng=%0d n=%0d half=%0d", kind.name(), addr, eng, n, half); endfunction
          endclass
        
          class host_rand_seq extends uvm_sequence #(host_item);
 000006     int n_items = 150;
~000006     `uvm_object_utils(host_rand_seq)
~000006     function new(string name = "host_rand_seq"); super.new(name); endfunction
 000006     task body();
 001200       repeat (n_items) begin
 001200         host_item it = host_item::type_id::create("it");
 001200         start_item(it);
~001200         if (!it.randomize() with { kind dist {WR_REG := 15, RD_REG := 15, WR_IMEM := 10, RD_IMEM := 10, PUSH := 15,
                                                      POP := 10, TB_DRAIN := 15, TB_FILL := 10}; })
%000000           `uvm_fatal("SEQ", "randomize failed")
 001200         finish_item(it);
              end
            endtask
          endclass
        
          // Error frames: aborted writes, unknown commands, pushes into a full FIFO, pops from an empty FIFO.
          class host_error_seq extends uvm_sequence #(host_item);
~000003     `uvm_object_utils(host_error_seq)
~000003     function new(string name = "host_error_seq"); super.new(name); endfunction
            // argument names differ from the item fields, so the inline constraints need no local::
 000192     task one(host_kind_e want_kind, int want_n = 1, int want_eng = 0);
 000192       host_item it = host_item::type_id::create("it");
 000192       start_item(it);
~000192       if (!it.randomize() with { kind == want_kind; n == want_n; eng == want_eng; }) `uvm_fatal("SEQ", "randomize failed")
 000192       finish_item(it);
            endtask
 000003     task body();
 000012       for (int e = 0; e < 4; e++) begin
 000012         one(PUSH, 5, e);       // 5 words into a 4-word FIFO: the last one is dropped and counted
 000012         one(PUSH, 2, e);       // both dropped
 000012         one(TB_DRAIN, 1, e);
 000012         one(POP, 3, e);        // empty FIFO: reads 0 and counts errors
 000012         one(TB_FILL, 2, e);
 000012         one(POP, 4, e);        // 2 good words, then 2 empty reads
              end
 000036       repeat (12) one(ABORT_WR);
 000036       repeat (12) one(BAD_CMD);
 000024       repeat (8) begin one(WR_REG); one(RD_REG); end
            endtask
          endclass
        
          // ---------------- driver: SPI controller (mode 0, MSB first) and the engine-side FIFO ports ----------------
          class host_driver extends uvm_driver #(host_item);
~000006     `uvm_component_utils(host_driver)
            virtual host_if vif;
            uvm_analysis_port #(host_item) ap;
 000006     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000006     function void build_phase(uvm_phase phase);
 000006       ap = new("ap", this);
~000006       if (!uvm_config_db#(virtual host_if)::get(this, "", "vif", vif)) `uvm_fatal("DRV", "no vif")
            endfunction
        
 1046590     task wait_clks(int k); repeat (k) @(negedge vif.clk); endtask
        
 001091     task xfer(byte unsigned tx[$], int half, int stop_bits, ref byte unsigned rx[$]);
 001091       int bits = 0;
 001091       rx.delete();
 001091       @(negedge vif.clk); vif.csn <= 0; wait_clks(half);
~008143       foreach (tx[b]) begin
 008143         byte unsigned r = 0;
 065211         for (int k = 7; k >= 0; k--) begin
 065211           vif.mosi <= tx[b][k];
 065211           wait_clks(half);
 065211           r = {r[6:0], vif.miso};            // the controller samples MISO just before the rising edge
 065211           vif.sck <= 1; wait_clks(half); vif.sck <= 0;
 065211           bits++;
~065211           if (stop_bits > 0 && bits >= stop_bits) break;
                end
 008143         rx.push_back(r);
~008143         if (stop_bits > 0 && bits >= stop_bits) break;
              end
 001091       wait_clks(half); vif.csn <= 1; wait_clks(2 * half);
            endtask
        
%000000     task run_phase(uvm_phase phase);
%000000       vif.sck <= 0; vif.csn <= 1; vif.mosi <= 0; vif.tb_tx_pop <= 0; vif.tb_rx_push <= 0; vif.tb_rx_data <= 0;
%000000       @(posedge vif.clk iff vif.rst_n);
 001392       forever begin
 001392         host_item it;
 001392         byte unsigned tx[$];
 001392         seq_item_port.get_next_item(it);
 001392         tx.delete();
 001392         case (it.kind)
 000355           WR_REG, WR_IMEM, ABORT_WR: begin
 000355             tx.push_back(it.kind == WR_IMEM ? 8'h50 : 8'h10); tx.push_back(it.addr);
~000982             foreach (it.data[k]) begin tx.push_back(it.data[k][15:8]); tx.push_back(it.data[k][7:0]); end
 000355             xfer(tx, it.half, it.kind == ABORT_WR ? it.abort_bits : 0, it.rx);
                  end
 000334           RD_REG, RD_IMEM: begin
 000334             tx.push_back(it.kind == RD_IMEM ? 8'h60 : 8'h20); tx.push_back(it.addr);
 001976             repeat (2 * it.n) tx.push_back(0);
 000334             xfer(tx, it.half, 0, it.rx);
                  end
 000188           PUSH: begin
 000188             tx.push_back(8'h30 | it.eng);
~000610             foreach (it.data[k]) begin tx.push_back(it.data[k][15:8]); tx.push_back(it.data[k][7:0]); end
 000188             xfer(tx, it.half, 0, it.rx);
                  end
 000178           POP: begin
 000178             tx.push_back(8'h40 | it.eng);
 001152             repeat (2 * it.n) tx.push_back(0);
 000178             xfer(tx, it.half, 0, it.rx);
                  end
 000036           BAD_CMD: begin
 000036             tx.push_back({it.bad_hi, 4'h3}); tx.push_back(it.addr); tx.push_back(8'hA5); tx.push_back(8'h5A);
 000036             xfer(tx, it.half, 0, it.rx);
                  end
 000161           TB_DRAIN: begin                     // pop up to n words from the TX FIFO on the engine side
 000241             for (int k = 0; k < it.n; k++) begin
 000241               @(negedge vif.clk);
~000241               if (vif.tb_tx_empty[it.eng]) break;
 000241               it.data[k] = vif.tb_tx_data[16 * it.eng +: 16];
 000241               it.rx.push_back(8'(k));          // marks how many words were taken
 000241               vif.tb_tx_pop <= 4'b1 << it.eng;
 000241               @(negedge vif.clk); vif.tb_tx_pop <= 0;
                    end
                  end
 000140           TB_FILL: begin                      // push n words into the RX FIFO from the engine side
~000431             foreach (it.data[k]) begin
 000431               @(negedge vif.clk); vif.tb_rx_push <= 4'b1 << it.eng; vif.tb_rx_data <= it.data[k];
 000431               @(negedge vif.clk); vif.tb_rx_push <= 0;
                    end
                  end
                endcase
~001392         `uvm_info("DRV", $sformatf("%s data=%p rx=%p abort_bits=%0d", it.convert2string(), it.data, it.rx, it.abort_bits), UVM_HIGH)
 001392         ap.write(it);
 001392         seq_item_port.item_done();
              end
            endtask
          endclass
        
          // ---------------- scoreboard: model of the registers, program memory, FIFOs and error counter ----------------
          class host_scoreboard extends uvm_subscriber #(host_item);
~000006     `uvm_component_utils(host_scoreboard)
            virtual host_if vif;
            bit [15:0] regs[256];
            bit [15:0] imem[int];
            bit [15:0] txq[4][$];
            bit [15:0] rxq[4][$];
            int errors, n_checks, n_err;
            pemu_coverage cov;
 000006     function new(string name, uvm_component parent);
 000006       super.new(name, parent);
 001536       for (int k = 0; k < 256; k++) regs[k] = 16'(k * 16'h0101);
 000006       cov = new("host_spi");
 000006       cov.add_bin("write_reg");
 000006       cov.add_bin("read_reg");
 000006       cov.add_bin("write_imem");
 000006       cov.add_bin("read_imem");
 000006       cov.add_bin("push");
 000006       cov.add_bin("pop");
 000006       cov.add_bin("burst_4_plus");
 000006       cov.add_bin("addr_wrap");
 000006       cov.add_bin("push_full_error");
 000006       cov.add_bin("pop_empty_error");
 000006       cov.add_bin("abort_mid_command");
 000006       cov.add_bin("abort_mid_address");
 000006       cov.add_bin("abort_mid_word");
 000006       cov.add_bin("abort_after_words");
 000006       cov.add_bin("unknown_command");
 000006       cov.add_bin("max_speed");
 000006       cov.add_bin("slow_speed");
 000006       cov.add_bin("engine_0");
 000006       cov.add_bin("engine_1");
 000006       cov.add_bin("engine_2");
 000006       cov.add_bin("engine_3");
 000006       cov.add_bin("tx_drained");
 000006       cov.add_bin("rx_filled");
            endfunction
 000006     function void build_phase(uvm_phase phase);
~000006       if (!uvm_config_db#(virtual host_if)::get(this, "", "vif", vif)) `uvm_fatal("SB", "no vif")
            endfunction
 001433     function void check(string what, bit [15:0] got, bit [15:0] exp);
 001433       n_checks++;
~001433       if (got !== exp) begin n_err++; `uvm_error("SB", $sformatf("%s: got %h expected %h", what, got, exp)) end
            endfunction
 001186     function bit [15:0] word(host_item it, int k, int skip);
 001186       return {it.rx[skip + 2 * k], it.rx[skip + 2 * k + 1]};
            endfunction
 001392     function void write(host_item it);
 001137       if (it.half == 4) cov.sample("max_speed");
 000872       if (it.half >= 7) cov.sample("slow_speed");
 001392       case (it.kind)
 000153         WR_REG: begin
~000436           foreach (it.data[k]) regs[8'(it.addr + k)] = it.data[k];
 000153           cov.sample("write_reg");
 000089           if (it.n >= 4) cov.sample("burst_4_plus");
 000152           if (int'(it.addr) + it.n > 256) cov.sample("addr_wrap");
                end
 000183         RD_REG: begin
 000537           for (int k = 0; k < it.n; k++) check($sformatf("read_reg @%02h", 8'(it.addr + k)), word(it, k, 2), regs[8'(it.addr + k)]);
 000183           cov.sample("read_reg");
 000101           if (it.n >= 4) cov.sample("burst_4_plus");
 000181           if (int'(it.addr) + it.n > 256) cov.sample("addr_wrap");
                end
~000510         WR_IMEM: begin foreach (it.data[k]) imem[8'(it.addr + k)] = it.data[k]; cov.sample("write_imem"); end
 000151         RD_IMEM: begin
 000451           for (int k = 0; k < it.n; k++)
 000378             if (imem.exists(8'(it.addr + k))) check($sformatf("read_imem @%02h", 8'(it.addr + k)), word(it, k, 2), imem[8'(it.addr + k)]);
 000151           cov.sample("read_imem");
                end
 000188         PUSH: begin
~000610           foreach (it.data[k])
 000330             if (txq[it.eng].size() < 4) txq[it.eng].push_back(it.data[k]);
 000330             else begin errors++; cov.sample("push_full_error"); end
 000188           cov.sample("push"); cov.sample($sformatf("engine_%0d", it.eng));
                end
 000178         POP: begin
 000576           for (int k = 0; k < it.n; k++) begin
 000576             bit [15:0] exp = 0;
 000356             if (rxq[it.eng].size() > 0) exp = rxq[it.eng].pop_front();
 000356             else begin errors++; cov.sample("pop_empty_error"); end
 000576             check($sformatf("pop engine %0d", it.eng), word(it, k, 1), exp);
                  end
 000178           cov.sample("pop"); cov.sample($sformatf("engine_%0d", it.eng));
                end
 000036         ABORT_WR: begin
 000036           int done_words = (it.abort_bits >= 16) ? (it.abort_bits - 16) / 16 : 0;
 000036           for (int k = 0; k < done_words && k < it.n; k++) regs[8'(it.addr + k)] = it.data[k];
 000002           if (it.abort_bits < 8) cov.sample("abort_mid_command");
 000011           else if (it.abort_bits < 16) cov.sample("abort_mid_address");
 000012           else if (done_words == 0) cov.sample("abort_mid_word");
 000012           else cov.sample("abort_after_words");
                end
 000036         BAD_CMD: cov.sample("unknown_command");     // nothing may change: later reads check it
 000161         TB_DRAIN: begin
~000241           foreach (it.rx[k]) begin
~000241             if (txq[it.eng].size() == 0) begin n_err++; `uvm_error("SB", "TX FIFO had a word the model did not expect"); end
 000241             else check($sformatf("tx fifo %0d word", it.eng), it.data[k], txq[it.eng].pop_front());
 000241             cov.sample("tx_drained");
                  end
                end
 000140         TB_FILL: begin
~000431           foreach (it.data[k]) if (rxq[it.eng].size() < 4) rxq[it.eng].push_back(it.data[k]);
 000140           cov.sample("rx_filled");
                end
              endcase
            endfunction
 000006     function void check_phase(uvm_phase phase);
 000006       check("error counter (dropped pushes + empty pops)", 16'(vif.err_count), 16'(errors));
            endfunction
 000006     function void report_phase(uvm_phase phase);
~000006       `uvm_info("SB", $sformatf("checks=%0d mismatches=%0d", n_checks, n_err), UVM_LOW)
~000006       `uvm_info("COV", $sformatf("functional coverage = %0.1f%%%s", cov.percent(), cov.report()), UVM_LOW)
            endfunction
          endclass
        
          class host_env extends uvm_env;
~000006     `uvm_component_utils(host_env)
            uvm_sequencer #(host_item) sqr;
            host_driver drv;
            host_scoreboard sb;
 000006     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000006     function void build_phase(uvm_phase phase);
 000006       sqr = uvm_sequencer#(host_item)::type_id::create("sqr", this);
 000006       drv = host_driver::type_id::create("drv", this);
 000006       sb  = host_scoreboard::type_id::create("sb", this);
            endfunction
 000006     function void connect_phase(uvm_phase phase);
 000006       drv.seq_item_port.connect(sqr.seq_item_export);
 000006       drv.ap.connect(sb.analysis_export);
            endfunction
          endclass
        
          class host_base_test extends uvm_test;
%000000     `uvm_component_utils(host_base_test)
            host_env env;
 000006     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000006     function void build_phase(uvm_phase phase); env = host_env::type_id::create("env", this); endfunction
%000000     virtual task run_seq(); endtask
 000006     task run_phase(uvm_phase phase);
 000006       phase.raise_objection(this);
 000006       run_seq();
 000006       #1000;
 000006       phase.drop_objection(this);
            endtask
          endclass
        
          class host_rand_test extends host_base_test;
~000006     `uvm_component_utils(host_rand_test)
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     task run_seq(); host_rand_seq s = host_rand_seq::type_id::create("s"); s.n_items = 300; s.start(env.sqr); endtask
          endclass
        
          class host_error_test extends host_base_test;
~000006     `uvm_component_utils(host_error_test)
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     task run_seq();
 000003       host_error_seq e = host_error_seq::type_id::create("e");
 000003       host_rand_seq r = host_rand_seq::type_id::create("r");
 000003       e.start(env.sqr);
 000003       r.n_items = 100; r.start(env.sqr);
            endtask
          endclass
        endpackage
        
