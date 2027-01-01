package host_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  `include "pemu_coverage.sv"

  // One action: an SPI frame from the host, or an action on the engine side of a FIFO.
  typedef enum {WR_REG, RD_REG, WR_IMEM, RD_IMEM, PUSH, POP, BAD_CMD, ABORT_WR, TB_DRAIN, TB_FILL} host_kind_e;

  class host_item extends uvm_sequence_item;
    rand host_kind_e kind;
    rand bit [7:0]   addr;
    rand bit [1:0]   eng;
    rand bit [1:0]   page;            // program memory: 64-word page, sent in the command byte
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
    `uvm_object_utils(host_item)
    function new(string name = "host_item"); super.new(name); endfunction
    // the simulator does not size a dynamic array from a constraint, so the words are made here
    function void post_randomize();
      data = new[n];
      foreach (data[k]) data[k] = 16'($urandom);
    endfunction
    function string convert2string(); return $sformatf("%s addr=%02h eng=%0d n=%0d half=%0d", kind.name(), addr, eng, n, half); endfunction
  endclass

  class host_rand_seq extends uvm_sequence #(host_item);
    int n_items = 150;
    `uvm_object_utils(host_rand_seq)
    function new(string name = "host_rand_seq"); super.new(name); endfunction
    task body();
      repeat (n_items) begin
        host_item it = host_item::type_id::create("it");
        start_item(it);
        if (!it.randomize() with { kind dist {WR_REG := 15, RD_REG := 15, WR_IMEM := 10, RD_IMEM := 10, PUSH := 15,
                                              POP := 10, TB_DRAIN := 15, TB_FILL := 10}; })
          `uvm_fatal("SEQ", "randomize failed")
        finish_item(it);
      end
    endtask
  endclass

  // Error frames: aborted writes, unknown commands, pushes into a full FIFO, pops from an empty FIFO.
  class host_error_seq extends uvm_sequence #(host_item);
    `uvm_object_utils(host_error_seq)
    function new(string name = "host_error_seq"); super.new(name); endfunction
    // argument names differ from the item fields, so the inline constraints need no local::
    task one(host_kind_e want_kind, int want_n = 1, int want_eng = 0);
      host_item it = host_item::type_id::create("it");
      start_item(it);
      if (!it.randomize() with { kind == want_kind; n == want_n; eng == want_eng; }) `uvm_fatal("SEQ", "randomize failed")
      finish_item(it);
    endtask
    task body();
      for (int e = 0; e < 4; e++) begin
        one(PUSH, 5, e);       // 5 words into a 4-word FIFO: the last one is dropped and counted
        one(PUSH, 2, e);       // both dropped
        one(TB_DRAIN, 1, e);
        one(POP, 3, e);        // empty FIFO: reads 0 and counts errors
        one(TB_FILL, 2, e);
        one(POP, 4, e);        // 2 good words, then 2 empty reads
      end
      repeat (12) one(ABORT_WR);
      repeat (12) one(BAD_CMD);
      repeat (8) begin one(WR_REG); one(RD_REG); end
    endtask
  endclass

  // ---------------- driver: SPI controller (mode 0, MSB first) and the engine-side FIFO ports ----------------
  class host_driver extends uvm_driver #(host_item);
    `uvm_component_utils(host_driver)
    virtual host_if vif;
    uvm_analysis_port #(host_item) ap;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      ap = new("ap", this);
      if (!uvm_config_db#(virtual host_if)::get(this, "", "vif", vif)) `uvm_fatal("DRV", "no vif")
    endfunction

    task wait_clks(int k); repeat (k) @(negedge vif.clk); endtask

    task xfer(byte unsigned tx[$], int half, int stop_bits, ref byte unsigned rx[$]);
      int bits = 0;
      rx.delete();
      @(negedge vif.clk); vif.csn <= 0; wait_clks(half);
      foreach (tx[b]) begin
        byte unsigned r = 0;
        for (int k = 7; k >= 0; k--) begin
          vif.mosi <= tx[b][k];
          wait_clks(half);
          r = {r[6:0], vif.miso};            // the controller samples MISO just before the rising edge
          vif.sck <= 1; wait_clks(half); vif.sck <= 0;
          bits++;
          if (stop_bits > 0 && bits >= stop_bits) break;
        end
        rx.push_back(r);
        if (stop_bits > 0 && bits >= stop_bits) break;
      end
      wait_clks(half); vif.csn <= 1; wait_clks(2 * half);
    endtask

    task run_phase(uvm_phase phase);
      vif.sck <= 0; vif.csn <= 1; vif.mosi <= 0; vif.tb_tx_pop <= 0; vif.tb_rx_push <= 0; vif.tb_rx_data <= 0;
      @(posedge vif.clk iff vif.rst_n);
      forever begin
        host_item it;
        byte unsigned tx[$];
        seq_item_port.get_next_item(it);
        tx.delete();
        case (it.kind)
          WR_REG, WR_IMEM, ABORT_WR: begin
            tx.push_back(it.kind == WR_IMEM ? 8'h50 | it.page : 8'h10); tx.push_back(it.addr);
            foreach (it.data[k]) begin tx.push_back(it.data[k][15:8]); tx.push_back(it.data[k][7:0]); end
            xfer(tx, it.half, it.kind == ABORT_WR ? it.abort_bits : 0, it.rx);
          end
          RD_REG, RD_IMEM: begin
            tx.push_back(it.kind == RD_IMEM ? 8'h60 | it.page : 8'h20); tx.push_back(it.addr);
            repeat (2 * it.n) tx.push_back(0);
            xfer(tx, it.half, 0, it.rx);
          end
          PUSH: begin
            tx.push_back(8'h30 | it.eng);
            foreach (it.data[k]) begin tx.push_back(it.data[k][15:8]); tx.push_back(it.data[k][7:0]); end
            xfer(tx, it.half, 0, it.rx);
          end
          POP: begin
            tx.push_back(8'h40 | it.eng);
            repeat (2 * it.n) tx.push_back(0);
            xfer(tx, it.half, 0, it.rx);
          end
          BAD_CMD: begin
            tx.push_back({it.bad_hi, 4'h3}); tx.push_back(it.addr); tx.push_back(8'hA5); tx.push_back(8'h5A);
            xfer(tx, it.half, 0, it.rx);
          end
          TB_DRAIN: begin                     // pop up to n words from the TX FIFO on the engine side
            for (int k = 0; k < it.n; k++) begin
              @(negedge vif.clk);
              if (vif.tb_tx_empty[it.eng]) break;
              it.data[k] = vif.tb_tx_data[16 * it.eng +: 16];
              it.rx.push_back(8'(k));          // marks how many words were taken
              vif.tb_tx_pop <= 4'b1 << it.eng;
              @(negedge vif.clk); vif.tb_tx_pop <= 0;
            end
          end
          TB_FILL: begin                      // push n words into the RX FIFO from the engine side
            foreach (it.data[k]) begin
              @(negedge vif.clk); vif.tb_rx_push <= 4'b1 << it.eng; vif.tb_rx_data <= it.data[k];
              @(negedge vif.clk); vif.tb_rx_push <= 0;
            end
          end
        endcase
        `uvm_info("DRV", $sformatf("%s data=%p rx=%p abort_bits=%0d", it.convert2string(), it.data, it.rx, it.abort_bits), UVM_HIGH)
        ap.write(it);
        seq_item_port.item_done();
      end
    endtask
  endclass

  // ---------------- scoreboard: model of the registers, program memory, FIFOs and error counter ----------------
  class host_scoreboard extends uvm_subscriber #(host_item);
    `uvm_component_utils(host_scoreboard)
    virtual host_if vif;
    bit [15:0] regs[256];
    bit [15:0] imem[int];
    bit [15:0] txq[4][$];
    bit [15:0] rxq[4][$];
    int errors, n_checks, n_err;
    pemu_coverage cov;
    function new(string name, uvm_component parent);
      super.new(name, parent);
      for (int k = 0; k < 256; k++) regs[k] = 16'(k * 16'h0101);
      cov = new("host_spi");
      cov.add_bin("write_reg");
      cov.add_bin("read_reg");
      cov.add_bin("write_imem");
      cov.add_bin("read_imem");
      cov.add_bin("push");
      cov.add_bin("pop");
      cov.add_bin("burst_4_plus");
      cov.add_bin("addr_wrap");
      cov.add_bin("push_full_error");
      cov.add_bin("pop_empty_error");
      cov.add_bin("abort_mid_command");
      cov.add_bin("abort_mid_address");
      cov.add_bin("abort_mid_word");
      cov.add_bin("abort_after_words");
      cov.add_bin("unknown_command");
      cov.add_bin("max_speed");
      cov.add_bin("slow_speed");
      cov.add_bin("engine_0");
      cov.add_bin("engine_1");
      cov.add_bin("engine_2");
      cov.add_bin("engine_3");
      cov.add_bin("tx_drained");
      cov.add_bin("rx_filled");
    endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual host_if)::get(this, "", "vif", vif)) `uvm_fatal("SB", "no vif")
    endfunction
    function void check(string what, bit [15:0] got, bit [15:0] exp);
      n_checks++;
      if (got !== exp) begin n_err++; `uvm_error("SB", $sformatf("%s: got %h expected %h", what, got, exp)) end
    endfunction
    // word address {engine, page, word}; a burst runs on through pages and engines
    function bit [9:0] maddr(host_item it, int k); return 10'({it.addr[7:6], it.page, it.addr[5:0]} + 10'(k)); endfunction
    function bit [15:0] word(host_item it, int k, int skip);
      return {it.rx[skip + 2 * k], it.rx[skip + 2 * k + 1]};
    endfunction
    function void write(host_item it);
      if (it.half == 4) cov.sample("max_speed");
      if (it.half >= 7) cov.sample("slow_speed");
      case (it.kind)
        WR_REG: begin
          foreach (it.data[k]) regs[8'(it.addr + k)] = it.data[k];
          cov.sample("write_reg");
          if (it.n >= 4) cov.sample("burst_4_plus");
          if (int'(it.addr) + it.n > 256) cov.sample("addr_wrap");
        end
        RD_REG: begin
          for (int k = 0; k < it.n; k++) check($sformatf("read_reg @%02h", 8'(it.addr + k)), word(it, k, 2), regs[8'(it.addr + k)]);
          cov.sample("read_reg");
          if (it.n >= 4) cov.sample("burst_4_plus");
          if (int'(it.addr) + it.n > 256) cov.sample("addr_wrap");
        end
        WR_IMEM: begin foreach (it.data[k]) imem[maddr(it, k)] = it.data[k]; cov.sample("write_imem"); end
        RD_IMEM: begin
          for (int k = 0; k < it.n; k++)
            if (imem.exists(maddr(it, k))) check($sformatf("read_imem @%03h", maddr(it, k)), word(it, k, 2), imem[maddr(it, k)]);
          cov.sample("read_imem");
        end
        PUSH: begin
          foreach (it.data[k])
            if (txq[it.eng].size() < 4) txq[it.eng].push_back(it.data[k]);
            else begin errors++; cov.sample("push_full_error"); end
          cov.sample("push"); cov.sample($sformatf("engine_%0d", it.eng));
        end
        POP: begin
          for (int k = 0; k < it.n; k++) begin
            bit [15:0] exp = 0;
            if (rxq[it.eng].size() > 0) exp = rxq[it.eng].pop_front();
            else begin errors++; cov.sample("pop_empty_error"); end
            check($sformatf("pop engine %0d", it.eng), word(it, k, 1), exp);
          end
          cov.sample("pop"); cov.sample($sformatf("engine_%0d", it.eng));
        end
        ABORT_WR: begin
          int done_words = (it.abort_bits >= 16) ? (it.abort_bits - 16) / 16 : 0;
          for (int k = 0; k < done_words && k < it.n; k++) regs[8'(it.addr + k)] = it.data[k];
          if (it.abort_bits < 8) cov.sample("abort_mid_command");
          else if (it.abort_bits < 16) cov.sample("abort_mid_address");
          else if (done_words == 0) cov.sample("abort_mid_word");
          else cov.sample("abort_after_words");
        end
        BAD_CMD: cov.sample("unknown_command");     // nothing may change: later reads check it
        TB_DRAIN: begin
          foreach (it.rx[k]) begin
            if (txq[it.eng].size() == 0) begin n_err++; `uvm_error("SB", "TX FIFO had a word the model did not expect"); end
            else check($sformatf("tx fifo %0d word", it.eng), it.data[k], txq[it.eng].pop_front());
            cov.sample("tx_drained");
          end
        end
        TB_FILL: begin
          foreach (it.data[k]) if (rxq[it.eng].size() < 4) rxq[it.eng].push_back(it.data[k]);
          cov.sample("rx_filled");
        end
      endcase
    endfunction
    function void check_phase(uvm_phase phase);
      check("error counter (dropped pushes + empty pops)", 16'(vif.err_count), 16'(errors));
    endfunction
    function void report_phase(uvm_phase phase);
      `uvm_info("SB", $sformatf("checks=%0d mismatches=%0d", n_checks, n_err), UVM_LOW)
      `uvm_info("COV", $sformatf("functional coverage = %0.1f%%%s", cov.percent(), cov.report()), UVM_LOW)
    endfunction
  endclass

  class host_env extends uvm_env;
    `uvm_component_utils(host_env)
    uvm_sequencer #(host_item) sqr;
    host_driver drv;
    host_scoreboard sb;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase);
      sqr = uvm_sequencer#(host_item)::type_id::create("sqr", this);
      drv = host_driver::type_id::create("drv", this);
      sb  = host_scoreboard::type_id::create("sb", this);
    endfunction
    function void connect_phase(uvm_phase phase);
      drv.seq_item_port.connect(sqr.seq_item_export);
      drv.ap.connect(sb.analysis_export);
    endfunction
  endclass

  class host_base_test extends uvm_test;
    `uvm_component_utils(host_base_test)
    host_env env;
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    function void build_phase(uvm_phase phase); env = host_env::type_id::create("env", this); endfunction
    virtual task run_seq(); endtask
    task run_phase(uvm_phase phase);
      phase.raise_objection(this);
      run_seq();
      #1000;
      phase.drop_objection(this);
    endtask
  endclass

  class host_rand_test extends host_base_test;
    `uvm_component_utils(host_rand_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task run_seq(); host_rand_seq s = host_rand_seq::type_id::create("s"); s.n_items = 300; s.start(env.sqr); endtask
  endclass

  class host_error_test extends host_base_test;
    `uvm_component_utils(host_error_test)
    function new(string name, uvm_component parent); super.new(name, parent); endfunction
    task run_seq();
      host_error_seq e = host_error_seq::type_id::create("e");
      host_rand_seq r = host_rand_seq::type_id::create("r");
      e.start(env.sqr);
      r.n_items = 100; r.start(env.sqr);
    endtask
  endclass
endpackage
