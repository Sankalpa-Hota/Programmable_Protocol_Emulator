//      // verilator_coverage annotation
        package chip_pkg;
          import uvm_pkg::*;
          `include "uvm_macros.svh"
          `include "pemu_coverage.sv"
          `include "pemu_py.svh"
        
          // Shared state: functional coverage and observer counters (the observer runs in tb_top).
%000000   class chip_globals;
            static pemu_coverage cov;
            static int obs_checks, obs_errors, obs_cycles, mem_ops;
 000027     static bit obs_on = 1;
          endclass
        
          localparam int REG_CTRL = 0, REG_CMD = 1, REG_IRQ = 2, REG_STATUS = 3, REG_ID = 4, REG_PINS = 5;
 000210   function automatic int eng_base(int e); return 16 * (e + 1); endfunction
        
          // ---------------- one action for the pin-level driver ----------------
          typedef enum {XFER, PINS, WAIT} act_e;
%000000   class chip_item extends uvm_sequence_item;
            act_e         kind;
            byte unsigned tx[$];
            byte unsigned rx[$];
            int           half;
            bit [4:0]     ui_hi;           // engine pins 11..15 on ui[7:3]
            bit [7:0]     uio;             // engine pins 0..7 when nobody drives them
            int           clocks;
~001018     `uvm_object_utils(chip_item)
~001018     function new(string name = "chip_item"); super.new(name); half = 4; endfunction
          endclass
        
          // SPI controller (mode 0, MSB first) on ui[0]=SCK, ui[1]=CS_N, ui[2]=MOSI, MISO on uo[0]; pin driver.
          class chip_driver extends uvm_driver #(chip_item);
~000027     `uvm_component_utils(chip_driver)
            virtual chip_if vif;
 000027     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000027     function void build_phase(uvm_phase phase);
~000027       if (!uvm_config_db#(virtual chip_if)::get(this, "", "vif", vif)) `uvm_fatal("DRV", "no vif")
            endfunction
 885705     task wait_clks(int k); repeat (k) @(negedge vif.clk); endtask
%000000     task run_phase(uvm_phase phase);
%000000       vif.ui_in <= 8'h02; vif.uio_in <= 0;               // CS_N high, SCK low
%000000       @(posedge vif.clk iff vif.rst_n);
 001018       forever begin
 001018         chip_item it;
 001018         seq_item_port.get_next_item(it);
 001018         case (it.kind)
 000798           XFER: begin
 000798             it.rx.delete();
 000798             @(negedge vif.clk); vif.ui_in[1] <= 0; wait_clks(it.half);
~013558             foreach (it.tx[b]) begin
 013558               byte unsigned r = 0;
 108464               for (int k = 7; k >= 0; k--) begin
 108464                 vif.ui_in[2] <= it.tx[b][k];
 108464                 wait_clks(it.half);
 108464                 r = {r[6:0], vif.uo_out[0]};
 108464                 vif.ui_in[0] <= 1; wait_clks(it.half); vif.ui_in[0] <= 0;
                      end
 013558               it.rx.push_back(r);
                    end
 000798             wait_clks(it.half); vif.ui_in[1] <= 1; wait_clks(2 * it.half);
                  end
 000049           PINS: begin @(negedge vif.clk); vif.ui_in[7:3] <= it.ui_hi; vif.uio_in <= it.uio; end
 000171           WAIT: wait_clks(it.clocks);
                endcase
 001018         seq_item_port.item_done();
              end
            endtask
          endclass
        
          // ---------------- engine configuration (Config in sw/pemu/iss.py) ----------------
 000036   class chip_cfg extends uvm_object;
            rand bit [15:0] clkdiv;
            rand bit [5:0]  wrap_top, wrap_bot, start, ev_pc;
            rand bit [3:0]  clkfrac, out_base, set_base, side_base, in_base, jmp_pin, ev_pin, pull_thresh, push_thresh;
            rand bit [4:0]  out_count;
            rand bit [2:0]  set_count, stuff_n;
            rand bit [1:0]  side_count, tx_mode;
            rand bit        side_dir, out_right, in_right, autopull, autopush, crc_on_out, crc_on_in, ev_en, ev_pol;
            rand bit        rx_nrzi, tx_diff, stuff_any, rx_sync, rx_code;
            rand bit [31:0] poly;
            rand bit [15:0] own;
%000000     `uvm_object_utils(chip_cfg)
~000063     function new(string name = "chip_cfg");
 000063       super.new(name);
 000063       wrap_top = 63;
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
 000063     function void regs(output bit [15:0] r[11], output bit [15:0] ev);
 000063       r[0] = clkdiv;
 000063       r[1] = {2'b0, wrap_top, 2'b0, wrap_bot};
 000063       r[2] = {4'b0, clkfrac, 2'b0, start};
 000063       r[3] = {7'b0, out_count, out_base};
 000063       r[4] = {rx_code, rx_sync, stuff_any, stuff_n, tx_diff, tx_mode, 1'b0, set_count, set_base};
 000063       r[5] = {8'b0, rx_nrzi, side_dir, side_count, side_base};
 000063       r[6] = {8'b0, jmp_pin, in_base};
 000063       r[7] = {2'b0, crc_on_in, crc_on_out, push_thresh, pull_thresh, autopush, autopull, in_right, out_right};
 000063       r[8] = own;
 000063       r[9] = poly[15:0];
 000063       r[10] = poly[31:16];
 000063       ev = {ev_en, ev_pol, 2'b0, ev_pin, 2'b0, ev_pc};
            endfunction
          endclass
        
          // ---------------- chip API used by the tests (the host driver of tb/common/chip.py) ----------------
          class chip_api;
            uvm_sequencer #(chip_item) sqr;
            virtual chip_if vif;
            bit [3:0] enabled;
            int half;
 000027     function new(); half = 4; endfunction
        
 000798     task xfer(byte unsigned tx[$], ref byte unsigned rx[$]);
 000798       chip_item it = chip_item::type_id::create("it");
 000798       it.kind = XFER; it.tx = tx; it.half = half;
 000798       it.set_sequencer(sqr);
 000798       sqr.execute_item(it);
 000798       rx = it.rx;
            endtask
 000406     task wr(int addr, bit [15:0] vals[$]);
 000406       byte unsigned tx[$], rx[$];
 000406       tx.push_back(8'h10); tx.push_back(8'(addr));
 001180       foreach (vals[k]) begin tx.push_back(vals[k][15:8]); tx.push_back(vals[k][7:0]); end
 000406       xfer(tx, rx);
            endtask
 000319     task wr1(int addr, bit [15:0] v); bit [15:0] q[$]; q.push_back(v); wr(addr, q); endtask
 000144     task rd(int addr, int n, output bit [15:0] vals[$]);
 000144       byte unsigned tx[$], rx[$];
 000144       tx.push_back(8'h20); tx.push_back(8'(addr));
 000816       repeat (2 * n) tx.push_back(0);
 000144       xfer(tx, rx);
 000144       vals.delete();
 000408       for (int k = 0; k < n; k++) vals.push_back({rx[2 + 2 * k], rx[3 + 2 * k]});
            endtask
 000108     task rd1(int addr, output bit [15:0] v); bit [15:0] q[$]; rd(addr, 1, q); v = q[0]; endtask
 000054     task write_imem(int addr, bit [15:0] words[$]);
 000054       byte unsigned tx[$], rx[$];
 000054       tx.push_back(8'h50); tx.push_back(8'(addr));
 003435       foreach (words[k]) begin tx.push_back(words[k][15:8]); tx.push_back(words[k][7:0]); end
 000054       xfer(tx, rx);
            endtask
 000030     task read_imem(int addr, int n, output bit [15:0] vals[$]);
 000030       byte unsigned tx[$], rx[$];
 000030       tx.push_back(8'h60); tx.push_back(8'(addr));
 001590       repeat (2 * n) tx.push_back(0);
 000030       xfer(tx, rx);
 000030       vals.delete();
 000795       for (int k = 0; k < n; k++) vals.push_back({rx[2 + 2 * k], rx[3 + 2 * k]});
            endtask
 000089     task push(int eng, bit [15:0] words[$]);
 000089       byte unsigned tx[$], rx[$];
 000089       tx.push_back(8'h30 | eng);
 000161       foreach (words[k]) begin tx.push_back(words[k][15:8]); tx.push_back(words[k][7:0]); end
 000089       xfer(tx, rx);
            endtask
 000075     task pop(int eng, int n, output bit [15:0] vals[$]);
 000075       byte unsigned tx[$], rx[$];
 000075       tx.push_back(8'h40 | eng);
 000168       repeat (2 * n) tx.push_back(0);
 000075       xfer(tx, rx);
 000075       vals.delete();
 000084       for (int k = 0; k < n; k++) vals.push_back({rx[1 + 2 * k], rx[2 + 2 * k]});
            endtask
 000171     task wait_clocks(int n);
 000171       chip_item it = chip_item::type_id::create("it");
 000171       it.kind = WAIT; it.clocks = n;
 000171       it.set_sequencer(sqr);
 000171       sqr.execute_item(it);
            endtask
 000049     task set_pins(bit [4:0] ui_hi, bit [7:0] uio);
 000049       chip_item it = chip_item::type_id::create("it");
 000049       it.kind = PINS; it.ui_hi = ui_hi; it.uio = uio;
 000049       it.set_sequencer(sqr);
 000049       sqr.execute_item(it);
            endtask
 000063     task config_eng(int e, chip_cfg c);
 000063       bit [15:0] r[11], ev; bit [15:0] q[$];
 000063       c.regs(r, ev);
 000693       foreach (r[k]) q.push_back(r[k]);
 000063       wr(eng_base(e), q);
 000063       wr1(eng_base(e) + 14, ev);
            endtask
 000027     task start(bit [3:0] mask);
 000027       wr1(REG_CMD, {8'b0, mask, mask});
 000027       enabled |= mask;
 000027       wr1(REG_CTRL, {12'b0, enabled});
            endtask
 000039     task stop(bit [3:0] mask);
 000039       enabled &= ~mask;
 000039       wr1(REG_CTRL, {12'b0, enabled});
            endtask
            // Assemble with the project's assembler (through the DPI bridge), load at the program's origin,
            // and configure: wrap, side count and start come from the program, as in chip.py load().
 000027     task load(int e, string src, chip_cfg c, bit [15:0] own, bit [15:0] clkdiv = 0);
 000027       bit [15:0] words[$];
 000027       int n, origin;
 000027       void'(py_exec($sformatf("_w, _p = asm(%s)", pyq(src))));
 000027       n = int'(py_eval_int("len(_p.words)"));
 000027       origin = int'(py_eval_int("_p.origin"));
 000159       for (int k = 0; k < n; k++) words.push_back(16'(py_eval_int($sformatf("_p.words[%0d]", k))));
 000027       c.wrap_bot = 6'(py_eval_int("_p.wrap_bottom"));
 000027       c.wrap_top = 6'(py_eval_int("_p.wrap_top"));
 000027       c.side_count = 2'(py_eval_int("_p.side_count"));
 000027       c.start = 6'(origin);
 000027       c.clkdiv = clkdiv;
 000027       c.own = own;
 000027       stop(4'b1 << e);
 000027       write_imem((e << 6) | origin, words);
 000027       config_eng(e, c);
            endtask
%000000     function int label(string l); return int'(py_eval_int($sformatf("_p.labels['%s']", l))); endfunction
 000027     static function string pyq(string s);
 000027       string o = "'''";
~002445       foreach (s[i]) if (s[i] == "\\") o = {o, "\\\\"}; else o = {o, s.substr(i, i)};
 000027       return {o, "'''"};
            endfunction
 000075     task status(output bit [15:0] st); rd1(REG_STATUS, st); endtask
          endclass
        
          class chip_env extends uvm_env;
~000027     `uvm_component_utils(chip_env)
            uvm_sequencer #(chip_item) sqr;
            chip_driver drv;
 000027     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000027     function void build_phase(uvm_phase phase);
 000027       sqr = uvm_sequencer#(chip_item)::type_id::create("sqr", this);
 000027       drv = chip_driver::type_id::create("drv", this);
~000027       if (chip_globals::cov == null) begin
 000027         chip_globals::cov = new("chip");
~000864         foreach (BINS[i]) chip_globals::cov.add_bin(BINS[i]);
              end
            endfunction
 000027     function void connect_phase(uvm_phase phase); drv.seq_item_port.connect(sqr.seq_item_export); endfunction
 000027     static string BINS[] = '{
              // the 19 bins of tb/05_chip
 000027       "reg_reset_values", "reg_rw_all", "imem_readback", "imem_blocked_while_running", "four_engines_run",
 000027       "pin_priority", "uio_oe_follows_dir", "unowned_pin_input", "host_irq_set", "host_irq_clear", "engine_irq",
 000027       "cmd_restart", "cmd_fifo_clear", "host_err_set", "host_err_clear", "status_bits", "uart_out_pin",
 000027       "uo_pin_driven", "random_programs",
              // added by the UVM bench
 000027       "imem_write_refused_every_engine", "imem_read_refused_running", "fifo_overflow_through_pins",
 000027       "fifo_underflow_through_pins", "status_tx_full_every_engine", "restart_mid_byte", "restart_clears_fifo",
 000027       "pbuf_lent_and_used", "pbuf_host_access_while_lent", "pbuf_owner_reenabled_after_lending",
 000027       "observer_saw_mem_ops", "id_read_only", "crc_x_read_only"};
 000027     function void report_phase(uvm_phase phase);
              `uvm_info("OBS", $sformatf("observer clocks=%0d checks=%0d mismatches=%0d", chip_globals::obs_cycles,
~000027                                  chip_globals::obs_checks, chip_globals::obs_errors), UVM_LOW)
~000027       `uvm_info("COV", $sformatf("functional coverage = %0.1f%%%s", chip_globals::cov.percent(), chip_globals::cov.report()), UVM_LOW)
            endfunction
          endclass
        
          // ---------------- tests ----------------
          class chip_base_test extends uvm_test;
%000000     `uvm_component_utils(chip_base_test)
            chip_env env;
            chip_api c;
            int n_err;
 000027     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000027     function void build_phase(uvm_phase phase); env = chip_env::type_id::create("env", this); endfunction
~000096     function void hit(string b, bit cond = 1); if (cond) chip_globals::cov.sample(b); endfunction
 001257     function void check(string what, longint got, longint exp);
~001257       if (got !== exp) begin n_err++; `uvm_error("CHK", $sformatf("%s: got %0h expected %0h", what, got, exp)) end
            endfunction
%000000     virtual task body(); endtask
 000027     task run_phase(uvm_phase phase);
 000027       phase.raise_objection(this);
 000027       c = new();
 000027       c.sqr = env.sqr;
~000027       if (!uvm_config_db#(virtual chip_if)::get(this, "", "vif", c.vif)) `uvm_fatal("TEST", "no vif")
 000027       c.wait_clocks(4);
 000027       body();
 000027       c.wait_clocks(20);
 000027       phase.drop_objection(this);
            endtask
          endclass
        
          class chip_registers_test extends chip_base_test;
~000006     `uvm_component_utils(chip_registers_test)
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     task body();
 000003       bit [15:0] q[$], v, vals[$], ev_got;
 000003       bit [15:0] MASKS[11] = '{16'hFFFF, 16'h3F3F, 16'h0F3F, 16'h01FF, 16'hFFFF, 16'h00FF, 16'h00FF, 16'h3FFF, 16'hFFFF, 16'hFFFF, 16'hFFFF};
 000003       bit [15:0] RESET[11] = '{16'h0000, 16'h3F00, 0, 0, 0, 0, 0, 0, 0, 0, 0};
 000003       c.rd1(REG_ID, v); check("ID", v, 16'h5045);
 000003       c.rd1(REG_CTRL, v); check("CTRL reset", v, 0);
 000003       c.rd1(REG_IRQ, v); check("IRQ reset", v, 0);
 000012       for (int e = 0; e < 4; e++) begin
 000012         c.rd(eng_base(e), 11, q);
 000132         foreach (RESET[k]) check($sformatf("engine %0d reg %0d reset", e, k), q[k], RESET[k]);
              end
 000003       hit("reg_reset_values");
 000012       for (int e = 0; e < 4; e++) begin
 000012         vals.delete();
 000132         repeat (11) vals.push_back(16'($urandom));
 000012         c.wr(eng_base(e), vals);
 000012         c.rd(eng_base(e), 11, q);
 000132         foreach (MASKS[k]) check($sformatf("engine %0d reg %0d rw", e, k), q[k], vals[k] & MASKS[k]);
 000012         q.delete(); q.push_back(16'hFFFF); q.push_back(16'hFFFF); q.push_back(16'hFFFF);
 000012         c.wr(eng_base(e) + 11, q);
 000012         c.rd(eng_base(e) + 11, 3, q);
~000036         foreach (q[k]) check($sformatf("engine %0d crc/x read-only %0d", e, k), q[k], 0);
 000012         v = 16'($urandom);
 000012         c.wr1(eng_base(e) + 14, v);
 000012         c.rd1(eng_base(e) + 14, ev_got);
 000012         check($sformatf("engine %0d EVCFG", e), ev_got, v & 16'hCF3F);
              end
 000003       hit("reg_rw_all"); hit("crc_x_read_only");
 000003       c.wr1(REG_ID, 0);
 000003       c.rd1(REG_ID, v); check("ID read-only", v, 16'h5045);
 000003       hit("id_read_only");
            endtask
          endclass
        
          class chip_imem_test extends chip_base_test;
~000006     `uvm_component_utils(chip_imem_test)
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     task body();
 000003       bit [15:0] words[$], q[$], st;
 000768       repeat (256) words.push_back(16'($urandom));
 000003       c.write_imem(0, words);
 000003       c.read_imem(0, 256, q);
~000768       foreach (words[k]) check($sformatf("imem readback %0d", k), q[k], words[k]);
 000003       hit("imem_readback");
              // every engine: a write to a running engine's memory is refused and flagged
 000012       for (int e = 0; e < 4; e++) begin
 000012         bit [15:0] one[$];
 000012         c.wr1(REG_CTRL, 16'(1 << e));
 000012         one.push_back(16'hFFFF);
 000012         c.write_imem(e << 6, one);
 000012         c.status(st);
 000012         check($sformatf("HOST_ERR after write to running engine %0d", e), st[12], 1);
 000012         c.wr1(REG_CMD, 16'h100);
 000012         c.read_imem(e << 6, 1, q);                         // a read of a running engine is refused too
 000012         c.status(st);
 000012         check($sformatf("HOST_ERR after read of running engine %0d", e), st[12], 1);
 000012         c.wr1(REG_CMD, 16'h100);
 000012         c.wr1(REG_CTRL, 0);
 000012         c.read_imem(e << 6, 1, q);
 000012         check($sformatf("refused write left engine %0d memory unchanged", e), q[0], words[64 * e]);
              end
 000003       hit("imem_blocked_while_running"); hit("imem_write_refused_every_engine"); hit("imem_read_refused_running");
            endtask
          endclass
        
          class chip_uart_out_of_a_pin_test extends chip_base_test;
~000006     `uvm_component_utils(chip_uart_out_of_a_pin_test)
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
            bit trace[$];
            bit rec_on;
%000000     task record_uo1();
 002655       forever begin @(posedge c.vif.clk); if (rec_on) trace.push_back(c.vif.uo_out[1]); end
            endtask
 000003     task body();
 000003       chip_cfg cf = new();
 000003       bit [15:0] data[$];
 000003       byte unsigned got[$];
 000003       int bitw = 10, i;
 000003       string src = {".program uart_tx\n    set pins, 1\nstart:\n    pull block\n    set pins, 0\n    ldi x, 7\nbit:\n",
 000003                     "    out pins, 1\n    jmp x-- bit\n    set pins, 1\n    jmp start\n"};
 000003       cf.out_base = 9; cf.set_base = 9; cf.set_count = 1; cf.out_right = 1;
 000003       c.load(0, src, cf, 16'h0200, 4);
 000003       c.start(4'b0001);
 000003       fork record_uo1(); join_none
 000003       rec_on = 1;
 000003       data.push_back(8'h48); data.push_back(8'h69); data.push_back(8'h21);
 000003       c.push(0, data);
 000003       c.wait_clocks(400);
 000003       rec_on = 0;
 000003       i = 0;
 001476       while (i < int'(trace.size()) - 10 * bitw) begin
 001467         if (trace[i] == 1 && trace[i + 1] == 0) begin
 000009           int s = i + 1; byte unsigned v = 0;
 000072           for (int k = 0; k < 8; k++) v[k] = trace[s + bitw * (k + 1) + bitw / 2];
 000009           check("stop bit", trace[s + 9 * bitw + bitw / 2], 1);
 000009           got.push_back(v);
 000009           i = s + 9 * bitw;
                end
 001476         i++;
              end
 000003       check("byte count on uo[1]", got.size(), 3);
~000009       foreach (got[k]) check($sformatf("byte %0d on uo[1]", k), got[k], data[k]);
 000003       hit("uart_out_pin", got.size() == 3 && got[0] == 8'h48 && got[1] == 8'h69 && got[2] == 8'h21);
 000003       hit("uo_pin_driven");
            endtask
          endclass
        
          class chip_ownership_and_oe_test extends chip_base_test;
~000006     `uvm_component_utils(chip_ownership_and_oe_test)
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     task body();
 000003       int exp_val;
 000012       for (int e = 0; e < 4; e++) begin
 000012         chip_cfg cf = new();
 000012         cf.set_base = 0; cf.set_count = 4;
 000012         c.load(e, $sformatf(".origin %0d\nset pindirs, 5\nset pins, %0d\nend: jmp end\n", 8 * e, e + 1 + 4 * e),
 000012                cf, e < 3 ? 16'h000F : 16'h0003);
              end
 000003       c.start(4'b1111);
 000003       c.wait_clocks(20);
 000003       exp_val = ((3 + 1 + 12) & 3) | ((2 + 1 + 8) & 12);
 000003       check("uio_out pins 0-3", c.vif.uio_out & 8'h0F, exp_val);
 000003       check("uio_oe pins 0-3", c.vif.uio_oe & 8'h0F, 5);
 000003       check("uio_oe unowned pins 4-7", c.vif.uio_oe & 8'hF0, 0);
 000003       hit("pin_priority"); hit("uio_oe_follows_dir"); hit("unowned_pin_input");
            endtask
          endclass
        
          class chip_control_test extends chip_base_test;
~000006     `uvm_component_utils(chip_control_test)
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     task body();
 000003       chip_cfg cf = new();
 000003       bit [15:0] v, st, q[$], w[$];
 000003       c.wr1(REG_IRQ, 16'hA500); c.rd1(REG_IRQ, v); check("host irq set", v, 8'hA5); hit("host_irq_set");
 000003       c.wr1(REG_IRQ, 16'h0021); c.rd1(REG_IRQ, v); check("host irq clear", v, 8'h84); hit("host_irq_clear");
 000003       c.load(1, "irq set 1\nin pins, 4\npush\nend: jmp end\n", cf, 0);
 000003       w.push_back(1); w.push_back(2); w.push_back(3); w.push_back(4);
 000003       c.push(1, w);
 000003       c.status(st); check("STATUS tx full eng1", st[1], 1);
 000003       c.start(4'b0010); hit("cmd_restart"); hit("cmd_fifo_clear");
 000003       c.wait_clocks(20);
 000003       c.rd1(REG_IRQ, v); check("engine irq", v & 2, 2); hit("engine_irq");
 000003       c.status(st); check("STATUS after clear: tx not full", st[1], 0); check("STATUS rx not empty", st[5], 1); hit("status_bits");
 000003       c.pop(1, 2, q);
 000003       c.status(st); check("HOST_ERR set", st[12], 1); hit("host_err_set");
 000003       c.wr1(REG_CMD, 16'h100);
 000003       c.status(st); check("HOST_ERR cleared", st[12], 0); hit("host_err_clear");
            endtask
          endclass
        
          // FIFO overflow and underflow through the pins, on every engine, and the STATUS bits.
          class chip_host_error_test extends chip_base_test;
~000006     `uvm_component_utils(chip_host_error_test)
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     task body();
 000003       bit [15:0] st, q[$], w[$];
 000012       for (int e = 0; e < 4; e++) begin
 000060         w.delete(); repeat (5) w.push_back(16'($urandom));
 000012         c.push(e, w);                                      // engines stopped: the 5th word overflows
 000012         c.status(st);
 000012         check($sformatf("STATUS tx full eng%0d", e), st[e], 1);
 000012         check($sformatf("HOST_ERR after overflow eng%0d", e), st[12], 1);
 000012         c.wr1(REG_CMD, 16'h100);
 000012         c.pop(e, 1, q);                                    // RX FIFO empty: underflow, reads 0
 000012         check($sformatf("pop of empty FIFO eng%0d reads 0", e), q[0], 0);
 000012         c.status(st);
 000012         check($sformatf("HOST_ERR after underflow eng%0d", e), st[12], 1);
 000012         c.wr1(REG_CMD, 16'h100 | (16'h10 << e));           // clear HOST_ERR and the FIFOs
 000012         c.status(st);
 000012         check($sformatf("TX not full after clear eng%0d", e), st[e], 0);
              end
 000003       hit("fifo_overflow_through_pins"); hit("fifo_underflow_through_pins"); hit("status_tx_full_every_engine");
            endtask
          endclass
        
          // Restart during activity: an engine sending UART bytes is restarted in the middle of a byte.
          class chip_restart_test extends chip_base_test;
~000006     `uvm_component_utils(chip_restart_test)
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     task body();
 000003       chip_cfg cf = new();
 000003       bit [15:0] w[$], st;
 000003       string src = {"    set pins, 1\nstart:\n    pull block\n    set pins, 0\n    ldi x, 7\nbit:\n",
 000003                     "    out pins, 1\n    jmp x-- bit\n    set pins, 1\n    jmp start\n"};
 000003       cf.out_base = 9; cf.set_base = 9; cf.set_count = 1; cf.out_right = 1;
 000003       c.load(0, src, cf, 16'h0200, 4);
 000003       c.start(4'b0001);
 000003       w.push_back(8'h55); w.push_back(8'hAA); w.push_back(8'h0F); w.push_back(8'hF0);
 000003       c.push(0, w);
 000003       c.wait_clocks(37);                                   // inside the first byte
 000003       c.wr1(REG_CMD, 16'h0001);                           // restart only: FIFO kept
 000003       hit("restart_mid_byte");
 000003       c.wait_clocks(300);
 000003       c.wr1(REG_CMD, 16'h0011);                           // restart and clear
 000003       c.status(st);
 000003       check("TX FIFO not full after restart with clear", st[0], 0);
 000003       hit("restart_clears_fifo");
 000003       c.wait_clocks(50);
            endtask
          endclass
        
          // Packet buffer: engine 0 borrows engine 1's memory, the host reads that memory while it is lent,
          // and engine 1 runs its own program after the lending stops. The observer checks every clock.
          class chip_pbuf_test extends chip_base_test;
~000006     `uvm_component_utils(chip_pbuf_test)
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003     task body();
 000003       chip_cfg cf0 = new(), cf1 = new();
 000003       bit [15:0] w[$], q[$], fill[$];
 000003       string src0 = {"    pull block\n    mov isr, osr\n    mem seek 5\n    mem write\n    pull block\n",
 000003                      "    mov isr, osr\n    mem write\n    mem seek 5\n    mem read\n    mov isr, osr\n    push\n",
 000003                      "    mem read\n    mov isr, osr\n    push\n    mem tell\n    mov isr, x\n    push\nend: jmp end\n"};
 000192       repeat (64) fill.push_back(16'h1111);
 000003       c.write_imem(1 << 6, fill);                         // engine 1's memory, engine 1 stopped
 000003       cf0.clkdiv = 0;
 000003       c.load(0, src0, cf0, 0, 0);
 000003       c.start(4'b0001);
 000003       w.push_back(16'hBEEF); c.push(0, w);
 000003       c.wait_clocks(40);
 000003       c.read_imem((1 << 6) | 5, 1, q);                     // host access while the memory is lent
 000003       check("host reads the buffer word written by engine 0", q[0], 16'hBEEF);
 000003       hit("pbuf_host_access_while_lent");
 000003       w.delete(); w.push_back(16'hCAFE); c.push(0, w);
 000003       c.wait_clocks(80);
 000003       c.pop(0, 3, q);
 000003       check("buffer word 5 read back by engine 0", q[0], 16'hBEEF);
 000003       check("buffer word 6 read back by engine 0", q[1], 16'hCAFE);
 000003       check("MEM TELL after the second read", q[2], 7);
 000003       hit("pbuf_lent_and_used", q[0] == 16'hBEEF && q[1] == 16'hCAFE);
              // engine 1 now runs its own program from its memory (the refetch after lending)
 000003       c.stop(4'b0001);
 000003       cf1.set_base = 4; cf1.set_count = 1;
 000003       c.load(1, "set pins, 1\nset pins, 0\nend: jmp end\n", cf1, 16'h0010, 0);
 000003       c.start(4'b0010);
 000003       c.wait_clocks(20);
 000003       hit("pbuf_owner_reenabled_after_lending");
 000003       hit("observer_saw_mem_ops", chip_globals::mem_ops > 0);
            endtask
          endclass
        
          // Four engines run random programs at once while the host pushes, pops, toggles pins and IRQ flags.
          class chip_four_engines_random_test extends chip_base_test;
~000006     `uvm_component_utils(chip_four_engines_random_test)
 000003     function new(string name, uvm_component parent); super.new(name, parent); endfunction
 002304     function bit [15:0] random_word();
 002304       int op, arg;
 002304       int r = $urandom_range(0, 64);                     // weights below sum to 65
 002304       int SEL[3] = '{0, 1, 3};
 002304       int W[11] = '{10, 4, 8, 8, 6, 8, 4, 8, 6, 2, 1};
 002304       op = 0;
~009202       for (int k = 0, acc = 0; k < 11; k++) begin acc += W[k]; if (r < acc) begin op = k; break; end end
 000140       if (op == 1) arg = ($urandom_range(0, 1) << 8) | (SEL[$urandom_range(0, 2)] << 6) | $urandom_range(0, 15);
 002025       else if (op == 6) arg = ($urandom_range(0, 1) << 6) | $urandom_range(0, 7);
 002025       else arg = $urandom_range(0, 511);
 002304       return 16'((op << 12) | ($urandom_range(0, 7) << 9) | arg);
            endfunction
 000003     task body();
 000003       bit [15:0] words[$], q[$], w[$];
 000009       for (int rnd = 0; rnd < 3; rnd++) begin
 000009         words.delete();
 002304         repeat (256) words.push_back(random_word());
 000009         c.write_imem(0, words);
 000036         for (int e = 0; e < 4; e++) begin
 000036           chip_cfg cf = new();
~000036           if (!cf.randomize()) `uvm_fatal("TEST", "randomize failed")
 000036           cf.start = 6'($urandom_range(0, 63));
 000036           c.config_eng(e, cf);
                end
 000009         c.start(4'b1111);
 000270         repeat (30) begin
 000270           case ($urandom_range(0, 4))
 000062             0: begin w.delete(); w.push_back(16'($urandom)); c.push($urandom_range(0, 3), w); end
 000057             1: c.pop($urandom_range(0, 3), 1, q);
 000049             2: begin c.set_pins(5'($urandom), 8'($urandom)); c.wait_clocks($urandom_range(1, 20)); end
 000061             3: c.wr1(REG_IRQ, 16'($urandom));
 000041             default: c.wait_clocks($urandom_range(5, 50));
                  endcase
                end
 000009         c.stop(4'b1111);
              end
 000003       hit("four_engines_run"); hit("random_programs");
            endtask
          endclass
        endpackage
        
