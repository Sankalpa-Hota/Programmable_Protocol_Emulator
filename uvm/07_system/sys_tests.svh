// System tests: real protocol programs (sw/examples) on the whole chip, driven only through its pins,
// checked by the protocol agents. One UVM test per cocotb system test, plus new error-packet tests.

localparam int TX = 9, RX = 11;                            // uo[1], ui[3]
localparam int SCK = 0, MOSI = 1, MISO = 2, CS = 3;
localparam int SDA = 4, SCL = 5;
localparam int T_MOSI = 11, T_SCK = 12, T_CS = 13, T_MISO = 10;
localparam int PS2_DATA = 11, PS2_CLK = 12;
localparam int LED = 15;
localparam int TDI = 0, TMS = 1, TCK = 2, TDO = 3;
localparam int USB_DP = 4, USB_DM = 5;
localparam int ETH_TDP = 4, ETH_TDN = 5, ETH_RDP = 6, ETH_RDN = 7;

string BINS[$] = '{"usb_ls_tx_data0", "usb_ls_tx_data1_stuffing", "usb_ls_tx_eop", "usb_ls_rx_even", "usb_ls_rx_odd_stuffing",
  "usb_ls_rx_handshake", "usb_ls_rx_bad_crc", "usb_ls_rx_rate_fast", "usb_ls_rx_rate_slow",
  "eth10_frame", "eth10_tp_idl", "eth10_link_pulse", "eth10_link_interval", "eth10_buf_min_frame",
  "eth10_buf_max_frame", "eth10_rx_min_frame", "eth10_rx_odd_frame", "eth10_rx_max_frame", "eth10_rx_rate_fast",
  "eth10_rx_rate_slow", "eth10_loopback", "uart_tx_115200", "uart_tx_1M", "uart_rx_115200", "uart_rx_1M", "uart_rx_framing_error",
  "uart_concurrent", "spi_mode0", "spi_mode1", "spi_mode2", "spi_mode3",
  "i2c_100k", "i2c_400k", "i2c_stretch", "i2c_nack_addr", "i2c_repeated_start",
  "spi_target", "spi_target_filler", "spi_target_rearm", "spi_target_abort", "i2c_stop_after_nack", "uart_autobaud",
  "ps2_rx", "ps2_bad_parity_seen", "ws2812", "jtag_idcode", "jtag_bypass",
  // new in the UVM bench
  "uart_rx_break", "eth10_rx_bad_fcs", "eth10_rx_runt", "usb_ls_tx_bad_pid_rejected",
  // protocols beyond the core set (sys_tests2.svh)
  "par8_write", "par8_read", "par8_bus_turnaround", "par8_capture", "par8_capture_fast", "par8_ready_wait", "par8_ready_back_to_back",
  "can_tx_ack", "can_tx_stuffing", "can_tx_noack", "can_rx", "can_rx_stuffing", "can_rx_bad_crc", "can_rx_ack_full_slot",
  "can_arb_lost", "can_arb_won", "nrz_5clk", "nrz_10clk", "swd_read", "swd_write_read", "onewire_presence", "onewire_write_read",
  "onewire_no_device", "jtag_user_dr", "ps2_host_rx", "ps2_host_reset", "ps2_host_leds", "concurrent_four_protocols",
  "usb_fs_tx_short", "usb_fs_tx_stuffing", "usb_fs_tx_64_bytes", "usb_fs_rx_even", "usb_fs_rx_odd_stuffing", "usb_fs_rx_handshake",
  "usb_fs_rx_bad_crc", "usb_fs_rx_64_bytes", "usb_fs_rx_rate_fast", "usb_fs_rx_rate_slow"};

function automatic iq q3(int a, int b, int c); iq r; r.push_back(a); r.push_back(b); r.push_back(c); return r; endfunction

class sys_base extends uvm_test;
  `uvm_component_utils(sys_base)
  host_agent h;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  virtual function real period_ns(); return 20.0; endfunction
  virtual function int od_mask(); return 0; endfunction
  virtual task body(); endtask

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(virtual sys_if)::get(this, "", "vif", bv)) `uvm_fatal("TEST", "no vif")
    cov = new("system");
    foreach (BINS[k]) cov.add_bin(BINS[k]);
  endfunction

  task run_phase(uvm_phase phase);
    int e;
    phase.raise_objection(this);
    bv.half_ns = period_ns() / 2;
    f_clk_hz = 1.0e9 / period_ns();
    bv.open_drain = od_mask();
    bv.rst_n = 0;
    clks(5); @(negedge bv.clk); bv.rst_n = 1; clks(4);
    py("import sys, os\nsys.path.insert(0, os.environ['PEMU_ROOT'] + '/uvm/07_system')\nimport sys_py\n");
    h = new();
    body();
    h.host_err(e);
    check_int("HOST_ERR (no FIFO overflow or underflow by the host)", e, 0);
    phase.drop_objection(this);
  endtask

  function void report_phase(uvm_phase phase);
    `uvm_info("SB", $sformatf("checks=%0d mismatches=%0d", n_checks, n_err), UVM_LOW)
    `uvm_info("COV", $sformatf("functional coverage = %0.1f%%%s", cov.percent(), cov.report()), UVM_LOW)
  endfunction

  // ---- program loaders (same configurations as the cocotb tests) ----
  task load_uart_tx(int eng, int baud, int origin = 0);
    iq d = ints(py_eval_str($sformatf("sys_py.div_frac(%0d, 8 * %0d)", int'(f_clk_hz), baud)));
    h.load(eng, $sformatf("sys_py.load(%0d, 'uart_tx', origin=%0d, clkdiv=%0d, clkfrac=%0d, own=%0d, out_right=1, out_base=%0d, set_base=%0d, set_count=1)",
                          eng, origin, d[0], d[1], 1 << TX, TX, TX));
  endtask
  task load_uart_rx(int eng, int baud, int origin = 0);
    iq d = ints(py_eval_str($sformatf("sys_py.div_frac(%0d, 8 * %0d)", int'(f_clk_hz), baud)));
    h.load(eng, $sformatf("sys_py.load(%0d, 'uart_rx', origin=%0d, clkdiv=%0d, clkfrac=%0d, own=0, in_right=1, in_base=%0d, jmp_pin=%0d)",
                          eng, origin, d[0], d[1], RX, RX));
  endtask
endclass

// ---------------- UART ----------------
class test_uart_tx extends sys_base;
  `uvm_component_utils(test_uart_tx)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    int bauds[2] = '{115200, 1000000};
    string bnames[2] = '{"uart_tx_115200", "uart_tx_1M"};
    iq data = '{8'h00, 8'hFF, 8'h55, 8'hA3, 8'h7E, 8'h81};
    foreach (bauds[i]) begin
      uart_mon mon = new(TX, bauds[i]);
      fork mon.run(); join_none
      load_uart_tx(0, bauds[i]);
      h.start(1);
      h.push_flow(0, data);
      wait_ns($floor(1.0e9 / bauds[i] * 10 * (data.size() + 2)));
      check_q($sformatf("UART TX %0d bytes", bauds[i]), mon.bytes, data);
      check_int($sformatf("UART TX %0d errors", bauds[i]), mon.errors.size(), 0);
      if (mon.bytes == data) cov.sample(bnames[i]);
      mon.stopped = 1;
      h.stop(1);
    end
  endtask
endclass

class test_uart_rx extends sys_base;
  `uvm_component_utils(test_uart_rx)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    int bauds[2] = '{115200, 1000000};
    string bnames[2] = '{"uart_rx_115200", "uart_rx_1M"};
    iq data = '{8'h31, 8'hC4, 8'h00, 8'hFF}, got; int irq;
    bv.drive(RX, 1);
    foreach (bauds[i]) begin
      load_uart_rx(1, bauds[i]);
      h.start(2);
      uart_send(RX, data, bauds[i]);
      h.pop_wait(1, data.size(), got);
      check_q($sformatf("UART RX %0d", bauds[i]), got, data);
      if (got == data) cov.sample(bnames[i]);
    end
    // framing error: stop bit low -> IRQ flag 0, byte dropped, receiver recovers
    uart_send(RX, '{8'h5A}, 1000000, 1, 0);
    wait_ns(3000);
    h.rd1(REG_IRQ, irq);
    check_int("framing error flag", irq & 1, 1);
    h.wr1(REG_IRQ, 1);
    uart_send(RX, '{8'h77}, 1000000);
    h.pop_wait(1, 1, got);
    check_q("byte after framing error", got, '{8'h77});
    if ((irq & 1) && eq(got, '{8'h77})) cov.sample("uart_rx_framing_error");
  endtask
endclass

// new: a break (line held low for 20 bit times) gives one framing error, no byte, and the receiver recovers
class test_uart_rx_break extends sys_base;
  `uvm_component_utils(test_uart_rx_break)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    iq got; int irq, st;
    bv.drive(RX, 1);
    load_uart_rx(1, 1000000);
    h.start(2);
    uart_send(RX, '{}, 1000000, 1, 1, 20);
    wait_ns(3000);
    h.rd1(REG_IRQ, irq);
    check_int("break: framing error flag", irq & 1, 1);
    h.rd1(REG_STATUS, st);
    check_int("break: no byte delivered", (st >> 5) & 1, 0);
    h.wr1(REG_IRQ, 1);
    uart_send(RX, '{8'h77, 8'h12}, 1000000);
    h.pop_wait(1, 2, got);
    check_q("bytes after the break", got, '{8'h77, 8'h12});
    if ((irq & 1) && eq(got, '{8'h77, 8'h12})) cov.sample("uart_rx_break");
  endtask
endclass

class test_uart_concurrent_loopback extends sys_base;
  `uvm_component_utils(test_uart_concurrent_loopback)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  bit wire_on = 1;
  task wire_tx_rx(); while (wire_on) begin bv.drive(RX, line(TX)); wait_ns(20); end endtask
  task body();
    iq data = '{8'h10, 8'h20, 8'h30, 8'hFE}, got;
    bv.drive(RX, 1);
    fork wire_tx_rx(); join_none
    load_uart_tx(0, 1000000, 0);
    load_uart_rx(1, 1000000, 8);
    h.start(3);
    h.push_flow(0, data);
    h.pop_wait(1, data.size(), got);
    check_q("looped bytes", got, data);
    if (got == data) cov.sample("uart_concurrent");
    wire_on = 0;
  endtask
endclass

class test_uart_autobaud extends sys_base;
  `uvm_component_utils(test_uart_autobaud)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    int baud = 76800, div; real true_clocks = f_clk_hz / baud; iq m, data = '{8'h12, 8'hEF, 8'h80}, got;
    bv.drive(RX, 1);
    h.load(1, $sformatf("sys_py.load(1, 'uart_autobaud', own=0, in_base=%0d)", RX));
    h.start(2);
    uart_send(RX, '{8'h55}, baud);
    h.pop_wait(1, 1, m);
    check_true("measured bit time within 1.5 clocks", m.size() == 1 && (m[0] - true_clocks <= 1.5) && (true_clocks - m[0] <= 1.5),
               $sformatf("measured %0d, true %0.2f", m.size() ? m[0] : -1, true_clocks));
    div = $rtoi(m[0] / 8.0 + 0.5) - 1;
    h.load(1, $sformatf("sys_py.load(1, 'uart_rx', clkdiv=%0d, own=0, in_right=1, in_base=%0d, jmp_pin=%0d)", div, RX, RX));
    h.start(2);
    uart_send(RX, data, baud);
    h.pop_wait(1, data.size(), got);
    check_q("bytes at the measured baud", got, data);
    if (got == data) cov.sample("uart_autobaud");
    `uvm_info("AUTOBAUD", $sformatf("measured %0d clocks per bit (true %0.2f), CLKDIV %0d", m[0], true_clocks, div), UVM_LOW)
  endtask
endclass

// ---------------- SPI ----------------
class test_spi_modes extends sys_base;
  `uvm_component_utils(test_spi_modes)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    iq frame = '{8'h9F, 8'h00, 8'h5A}, resp = '{8'h3C, 8'hA5, 8'h96}, got, w;
    int div = py_eval_int($sformatf("sys_py.div_only(%0d, 4 * 2500000)", int'(f_clk_hz)));
    for (int mode = 0; mode < 4; mode++) begin
      spi_periph dev = new(SCK, MOSI, MISO, CS, mode, resp);
      fork dev.run(); join_none
      h.load(2, $sformatf("sys_py.load(2, 'spi_controller_mode%0d', origin=16, clkdiv=%0d, own=%0d, side_base=%0d, out_base=%0d, in_base=%0d, set_base=%0d, set_count=1, out_right=0, pull_thresh=8, in_right=0)",
                          mode, div, (1 << SCK) | (1 << MOSI) | (1 << CS), SCK, MOSI, MISO, CS));
      h.start(4);
      w = '{2}; w.push_back(frame[0]); w.push_back(frame[1]); w.push_back(frame[2]);
      h.push_flow(2, w);
      wait_ns(20000);
      h.pop(2, 3, got);
      check_q($sformatf("mode %0d MOSI bytes at the device", mode), dev.last_frame, frame);
      check_q($sformatf("mode %0d MISO bytes at the host", mode), got, resp);
      check_int($sformatf("mode %0d device errors", mode), dev.errors.size(), 0);
      if (got == resp && dev.last_frame == frame) cov.sample($sformatf("spi_mode%0d", mode));
      h.stop(4);
      dev.stop();
    end
  endtask
endclass

class test_spi_target extends sys_base;
  `uvm_component_utils(test_spi_target)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    spi_ctl ctl = new(T_SCK, T_MOSI, T_MISO, T_CS, 500.0);
    iq got, rx, part;
    h.load(0, $sformatf("sys_py.load(0, 'spi_target_mode0', own=%0d, in_base=%0d, out_base=%0d, out_count=1, out_right=0, pull_thresh=8, in_right=0, ev_en=1, ev_pol=1, ev_pin=%0d, ev_label='start')",
                        1 << T_MISO, T_MOSI, T_MISO, T_CS));
    h.start(1);
    h.push_flow(0, q3(8'hC3, 8'h5A, 8'h01));
    ctl.frame('{8'h9F, 8'h10, 8'h20, 8'h30}, got);
    check_q("MISO from the device", got, '{8'hC3, 8'h5A, 8'h01, 8'hFF});
    h.pop_wait(0, 4, rx);
    check_q("MOSI bytes seen by the device", rx, '{8'h9F, 8'h10, 8'h20, 8'h30});
    if (eq(rx, '{8'h9F, 8'h10, 8'h20, 8'h30}) && eq(got[0:2], '{8'hC3, 8'h5A, 8'h01})) cov.sample("spi_target");
    if (got.size() == 4 && got[3] == 8'hFF) cov.sample("spi_target_filler");
    h.push_flow(0, '{8'h77});
    ctl.frame('{8'hAB}, got);
    check_q("second frame MISO", got, '{8'h77});
    h.pop_wait(0, 1, rx); check_q("second frame MOSI", rx, '{8'hAB});
    h.push_flow(0, '{8'h5A});
    ctl.frame('{8'h99}, got);
    check_q("third frame MISO (event re-armed)", got, '{8'h5A});
    h.pop_wait(0, 1, rx); check_q("third frame MOSI", rx, '{8'h99});
    if (eq(got, '{8'h5A})) cov.sample("spi_target_rearm");
    // aborted frame: CS rises in the middle of the second byte
    h.push_flow(0, '{8'h11, 8'h22});
    ctl.frame('{8'hC0, 8'hDE}, part, 12);
    check_int("aborted frame first reply byte", part[0], 8'h11);
    h.pop_wait(0, 1, rx); check_q("aborted frame: only whole MOSI bytes delivered", rx, '{8'hC0});
    h.push_flow(0, '{8'h5A});
    ctl.frame('{8'h99}, got);
    check_q("frame after an aborted frame starts clean", got, '{8'h5A});
    h.pop_wait(0, 1, rx); check_q("frame after an aborted frame MOSI", rx, '{8'h99});
    if (eq(got, '{8'h5A})) cov.sample("spi_target_abort");
  endtask
endclass

// ---------------- I2C ----------------
class test_i2c_eeprom extends sys_base;
  `uvm_component_utils(test_i2c_eeprom)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function int od_mask(); return (1 << SDA) | (1 << SCL); endfunction
  function int c(string kind, int arg = 0); return py_eval_int($sformatf("sys_py.i2c('%s', %0d)", kind, arg)); endfunction
  task body();
    int fs[2] = '{100000, 400000}; real st[2] = '{0.0, 3000.0}; string bnames[2] = '{"i2c_100k", "i2c_400k"};
    foreach (fs[i]) begin
      i2c_eeprom dev = new(SDA, SCL, 8'h50, st[i]);
      iq acks, got, w, nack;
      int div = py_eval_int($sformatf("sys_py.div_only(%0d, 8 * %0d)", int'(f_clk_hz), fs[i]));
      fork dev.run(); join_none
      h.load(0, $sformatf("sys_py.load(0, 'i2c_controller', origin=0, clkdiv=%0d, own=%0d, out_base=%0d, set_base=%0d, set_count=1, in_base=%0d, side_base=%0d, side_dir=1, out_right=0, in_right=0)",
                          div, (1 << SDA) | (1 << SCL), SDA, SDA, SDA, SCL));
      h.start(1);
      h.push_flow(0, q3(c("start"), c("write", 8'h50 << 1), c("write", 8'h10)));
      w = q3(c("write", 8'hDE), c("write", 8'hAD), c("write", 8'h42)); w.push_back(c("stop"));
      h.push_flow(0, w);
      h.pop_wait(0, 5, acks);
      check_q($sformatf("%0d Hz write ACKs", fs[i]), acks, '{0, 0, 0, 0, 0});
      check_q($sformatf("%0d Hz EEPROM contents", fs[i]), q3(dev.mem[8'h10], dev.mem[8'h11], dev.mem[8'h12]), '{8'hDE, 8'hAD, 8'h42});
      w = q3(c("start"), c("write", 8'h50 << 1), c("write", 8'h10)); w.push_back(c("rstart"));
      h.push_flow(0, w);
      h.push_flow(0, q3(c("write", (8'h50 << 1) | 1), c("read", 1), c("read", 1)));
      w = '{}; w.push_back(c("read", 0)); w.push_back(c("stop"));
      h.push_flow(0, w);
      h.pop_wait(0, 6, got);
      check_q($sformatf("%0d Hz read", fs[i]), got, '{0, 0, 0, 8'hDE, 8'hAD, 8'h42});
      if (eq(got, '{0, 0, 0, 8'hDE, 8'hAD, 8'h42})) cov.sample(bnames[i]);
      foreach (dev.log[k]) if (k > 0 && dev.log[k] == "S") cov.sample("i2c_repeated_start");
      if (st[i] > 0 && got.size() == 6 && eq(got[3:5], '{8'hDE, 8'hAD, 8'h42})) cov.sample("i2c_stretch");
      if (fs[i] == 100000) begin
        h.push_flow(0, q3(c("start"), c("write", 8'h23 << 1), c("stop")));
        h.pop_wait(0, 1, nack);
        check_q("NACK on wrong address", nack, '{1});
        if (eq(nack, '{1})) cov.sample("i2c_nack_addr");
        wait_ns(1.0e9 / fs[i] * 4);
        check_int("bus released (STOP) after the NACK", {line(SDA), line(SCL)}, 2'b11);
        check_true("target saw STOP after the NACK", dev.log.size() > 0 && dev.log[$] == "P",
                   dev.log.size() > 0 ? dev.log[$] : "no log");
        if (dev.log.size() > 0 && dev.log[$] == "P") cov.sample("i2c_stop_after_nack");
      end
      h.stop(1);
      dev.stop();
    end
  endtask
endclass

// ---------------- PS/2, WS2812, JTAG ----------------
class test_ps2_rx extends sys_base;
  `uvm_component_utils(test_ps2_rx)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    iq keys = q3(8'h1C, 8'hF0, 8'h1C), frames, dec; bit ok[4];
    bv.drive(PS2_DATA, 1); bv.drive(PS2_CLK, 1);
    h.load(2, $sformatf("sys_py.load(2, 'ps2_rx', own=0, in_base=%0d, in_right=1)", PS2_DATA));
    h.start(4);
    foreach (keys[k]) ps2_send(PS2_DATA, PS2_CLK, keys[k]);
    ps2_send(PS2_DATA, PS2_CLK, 8'h5A, 60000.0, 1);
    h.pop_wait(2, 4, frames);
    foreach (frames[k]) begin
      int f = frames[k];
      dec.push_back((f >> 1) & 8'hFF);
      ok[k] = ((f & 1) == 0) && (((f >> 10) & 1) == 1) && (($countones(f & 10'h3FE) & 1) == 1);
    end
    keys.push_back(8'h5A);
    check_q("PS/2 data", dec, keys);
    check_true("frame checks (last has bad parity)", ok[0] && ok[1] && ok[2] && !ok[3]);
    if (dec.size() >= 3 && dec[0:2] == keys[0:2]) cov.sample("ps2_rx");
    if (frames.size() == 4 && !ok[3]) cov.sample("ps2_bad_parity_seen");
  endtask
endclass

class test_ws2812 extends sys_base;
  `uvm_component_utils(test_ws2812)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    ws2812_mon mon = new(LED);
    iq f1 = '{8'hFF, 8'h00, 8'h80, 8'h01, 8'h55, 8'hAA, 8'h0F, 8'hF0, 8'h3C}, f2 = q3(8'h12, 8'h34, 8'h56);
    int div = py_eval_int($sformatf("sys_py.div_only(%0d, 1.0 / 120e-9)", int'(f_clk_hz)));
    fork mon.run(); join_none
    h.load(3, $sformatf("sys_py.load(3, 'ws2812', clkdiv=%0d, own=%0d, side_base=%0d, autopull=1, out_right=0, pull_thresh=8)", div, 1 << LED, LED));
    h.start(8);
    h.push_flow(3, f1);
    wait_ns(80000);
    h.push_flow(3, f2);
    wait_ns(60000);
    check_q("LED frame 1", mon.frames[0], f1);
    check_q("LED frame 2", mon.frames[1], f2);
    check_int("timing errors", mon.errors.size(), 0);
    if (mon.frames[0] == f1 && mon.frames[1] == f2 && mon.errors.size() == 0) cov.sample("ws2812");
    mon.stopped = 1;
  endtask
endclass

class test_jtag extends sys_base;
  `uvm_component_utils(test_jtag)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    jtag_tap tap = new(TCK, TMS, TDI, TDO, 32'h1BA00477);
    iq w, got; longint idc; string shifted;
    int div = py_eval_int($sformatf("sys_py.div_only(%0d, 4 * 1000000)", int'(f_clk_hz)));
    fork tap.run(); join_none
    h.load(0, $sformatf("sys_py.load(0, 'jtag', clkdiv=%0d, own=%0d, out_base=%0d, side_base=%0d, in_base=%0d, autopull=1, out_right=1, pull_thresh=0, autopush=1, in_right=1, push_thresh=8)",
                        div, (1 << TDI) | (1 << TMS) | (1 << TCK), TDI, TCK, TDO));
    h.start(1);
    w = ints(py_eval_str("sys_py.jtag_idcode_words()"));
    h.push_flow(0, w);
    h.pop_wait(0, w.size(), got);
    idc = py_eval_int({"sys_py.jtag_idcode_decode('", join_ints(got), "')"});
    check_int("IDCODE", idc, 32'h1BA00477);
    if (idc == 32'h1BA00477) cov.sample("jtag_idcode");
    w = ints(py_eval_str("sys_py.jtag_bypass_words([1, 0, 1, 1, 0, 0, 1, 0])"));
    h.push_flow(0, w);
    h.pop_wait(0, w.size(), got);
    shifted = py_eval_str({"sys_py.jtag_bypass_decode('", join_ints(got), "')"});
    check_q("BYPASS: TDO is TDI delayed by one clock", ints(shifted), '{0, 1, 0, 1, 1, 0, 0, 1, 0});
    if (eq(ints(shifted), '{0, 1, 0, 1, 1, 0, 0, 1, 0})) cov.sample("jtag_bypass");
    tap.stopped = 1;
  endtask
endclass

// ---------------- low-speed USB ----------------
class test_usb_ls_tx extends sys_base;
  `uvm_component_utils(test_usb_ls_tx)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task send_packet(int pid, iq data);
    iq padded = data, w;
    if (data.size() % 2) padded.push_back(0);
    w.push_back(data.size() - 1); w.push_back((pid << 8) | 8'h80);
    for (int i = 0; i < padded.size(); i += 2) w.push_back(padded[i] | (padded[i + 1] << 8));
    h.push_flow(0, w);
    wait_ns($floor(1.0e9 / 1.5e6 * (8 * (data.size() + 4) * 7 / 6 + 6)) + 20000);
  endtask
  task body();
    usb_mon mon = new(USB_DP, USB_DM);
    iq d0 = '{1, 2, 3, 4, 5, 6, 7, 8}, d1 = '{8'hFF, 8'hFF, 8'h7E, 8'h3F, 8'h00, 8'hFF}, e0, e1;
    iq df = ints(py_eval_str($sformatf("sys_py.div_frac(%0d, 1.5e6)", int'(f_clk_hz))));
    fork mon.run(); join_none
    h.load(0, $sformatf("sys_py.load(0, 'usb_ls_tx', clkdiv=%0d, clkfrac=%0d, own=%0d, out_right=1, autopull=1, out_base=%0d, set_base=%0d, set_count=2, tx_mode=2, tx_diff=1, stuff_n=6, stuff_any=0, crc_on_out=1, poly=0xA001)",
                        df[0], df[1], (1 << USB_DP) | (1 << USB_DM), USB_DP, USB_DP));
    h.start(1);
    send_packet(8'hC3, d0);
    send_packet(8'h4B, d1);
    e0 = '{8'hC3}; foreach (d0[k]) e0.push_back(d0[k]);
    e1 = '{8'h4B}; foreach (d1[k]) e1.push_back(d1[k]);
    check_int("USB packets decoded", mon.npk, 2);
    check_q("USB packet 1 (DATA0)", mon.packets[0], e0);
    check_q("USB packet 2 (DATA1, stuffing)", mon.packets[1], e1);
    check_int("USB receiver errors", mon.errors.size(), 0);
    if (mon.packets[0] == e0) cov.sample("usb_ls_tx_data0");
    if (mon.packets[1] == e1) cov.sample("usb_ls_tx_data1_stuffing");
    if (mon.npk == 2 && mon.errors.size() == 0) cov.sample("usb_ls_tx_eop");
    mon.stopped = 1;
    h.stop(1);
  endtask
endclass

class test_usb_ls_rx extends sys_base;
  `uvm_component_utils(test_usb_ls_rx)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  // host side of usb_ls_rx: pop words until IRQ flag 0 (packet complete) is set and the FIFO is empty
  task collect(output iq words);
    bit done = 0; int st, irq; iq one;
    words.delete();
    for (int k = 0; k < 2000; k++) begin
      h.rd1(REG_STATUS, st);
      if ((st >> 4) & 1) begin h.pop(0, 1, one); words.push_back(one[0]); end
      else if (done) break;
      else begin h.rd1(REG_IRQ, irq); done = irq & 1; end
    end
    h.wr1(REG_IRQ, 1);
  endtask
  task one_case(string bin, int pid, iq data, real rate, bit bad);
    iq words, bytes, exp; int crc, head, odd, rcrc;
    fork usb_send(USB_DP, USB_DM, pid, data, rate, bad); join_none
    collect(words);
    wait fork;
    if (words.size() < 3) begin check_true({bin, ": packet words"}, 0, $sformatf("%0d words", words.size())); return; end
    head = words[0]; odd = words[words.size() - 2]; rcrc = words[words.size() - 1];
    for (int i = 1; i < words.size() - 2; i++) begin bytes.push_back(words[i] & 8'hFF); bytes.push_back(words[i] >> 8); end
    if (odd == 8) void'(bytes.pop_back());
    exp = data;
    if ((pid & 3) == 3) begin crc = usb_crc16(data) ^ (bad ? 1 : 0); exp.push_back(crc & 8'hFF); exp.push_back(crc >> 8); end
    check_int({bin, ": PID"}, head >> 8, pid);
    check_int({bin, ": SYNC"}, head & 8'hFF, 8'h80);
    check_q({bin, ": bytes"}, bytes, exp);
    if (bad) check_true({bin, ": CRC16 residue shows the error"}, rcrc != 16'hB001);
    else check_int({bin, ": CRC16 register"}, rcrc, ((pid & 3) == 3) ? 16'hB001 : 16'hFFFF);
    if ((head >> 8) == pid && bytes == exp && (bad ? rcrc != 16'hB001 : rcrc == (((pid & 3) == 3) ? 16'hB001 : 16'hFFFF)))
      cov.sample(bin);
    wait_ns(10000);
  endtask
  task body();
    iq df = ints(py_eval_str($sformatf("sys_py.div_frac(%0d, 1.5e6)", int'(f_clk_hz))));
    bv.drive(USB_DP, 0); bv.drive(USB_DM, 1);
    h.load(0, $sformatf("sys_py.load(0, 'usb_ls_rx', clkdiv=%0d, clkfrac=%0d, own=0, in_base=%0d, in_right=1, out_right=1, out_base=12, autopush=1, tx_mode=2, stuff_n=6, stuff_any=0, rx_sync=1, rx_code=1, crc_on_in=1, poly=0xA001, ev_en=1, ev_pol=1, ev_pin=%0d, ev_label='sop')",
                        df[0], df[1], USB_DP, USB_DP));
    h.start(1);
    wait_ns(5000);
    one_case("usb_ls_rx_even", 8'hC3, '{1, 2, 3, 4, 5, 6, 7, 8}, 1.5e6, 0);
    one_case("usb_ls_rx_odd_stuffing", 8'h4B, '{8'hFF, 8'hFF, 8'h7E, 8'h3F, 8'h00}, 1.5e6, 0);
    one_case("usb_ls_rx_handshake", 8'hD2, '{}, 1.5e6, 0);
    one_case("usb_ls_rx_bad_crc", 8'hC3, '{8'hA5, 8'h5A}, 1.5e6, 1);
    one_case("usb_ls_rx_rate_fast", 8'h4B, '{8'h00, 8'hFF, 8'h80, 8'h7F, 8'h55}, 1.5e6 * 1.015, 0);
    one_case("usb_ls_rx_rate_slow", 8'hC3, '{8'hFE, 8'h01, 8'hAA, 8'hFF, 8'hFF, 8'h3C}, 1.5e6 * 0.985, 0);
    h.stop(1);
  endtask
endclass

// new: a packet whose PID check nibble is wrong must be rejected by the receiver model (sent by the chip)
class test_usb_ls_tx_bad_pid extends test_usb_ls_tx;
  `uvm_component_utils(test_usb_ls_tx_bad_pid)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    usb_mon mon = new(USB_DP, USB_DM);
    iq df = ints(py_eval_str($sformatf("sys_py.div_frac(%0d, 1.5e6)", int'(f_clk_hz))));
    bit seen = 0;
    fork mon.run(); join_none
    h.load(0, $sformatf("sys_py.load(0, 'usb_ls_tx', clkdiv=%0d, clkfrac=%0d, own=%0d, out_right=1, autopull=1, out_base=%0d, set_base=%0d, set_count=2, tx_mode=2, tx_diff=1, stuff_n=6, stuff_any=0, crc_on_out=1, poly=0xA001)",
                        df[0], df[1], (1 << USB_DP) | (1 << USB_DM), USB_DP, USB_DP));
    h.start(1);
    send_packet(8'hC4, '{1, 2});                // PID C4: check nibble does not match
    foreach (mon.errors[k]) if (mon.errors[k].substr(0, 15) == "PID check nibble") seen = 1;
    check_true("bad PID check nibble reported by the receiver model", seen);
    if (seen) cov.sample("usb_ls_tx_bad_pid_rejected");
    mon.stopped = 1;
    h.stop(1);
  endtask
endclass

// ---------------- 10BASE-T ----------------
function automatic iq preamble(); iq p; repeat (7) p.push_back(8'h55); p.push_back(8'hD5); return p; endfunction
function automatic iq eth_frame(string dst, string src, int etype, string payload, bit bad = 0);
  return ints(py_eval_str($sformatf("sys_py.eth_frame(%s, %s, 0x%0h, %s, %0d)", dst, src, etype, payload, bad)));
endfunction
function automatic iq to_words(iq b); iq w; for (int i = 0; i < b.size(); i += 2) w.push_back(b[i] | ((i + 1 < b.size() ? b[i + 1] : 0) << 8)); return w; endfunction

class test_eth10_tx extends sys_base;
  `uvm_component_utils(test_eth10_tx)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function real period_ns(); return 25.0; endfunction
  task body();
    eth_mon mon = new(ETH_TDP, ETH_TDN);
    iq data = '{8'hFF, 8'h00, 8'hA5, 8'h3C, 8'h12, 8'h34}, words = '{16'h5555, 16'h5555, 16'h5555, 16'hD555}, first, rest;
    h.load(0, $sformatf("sys_py.load(0, 'eth10_tx', clkdiv=3, own=%0d, out_right=1, autopull=1, out_base=%0d, set_base=%0d, set_count=2, tx_mode=3, tx_diff=1, stuff_n=0)",
                        (1 << ETH_TDP) | (1 << ETH_TDN), ETH_TDP, ETH_TDP));
    h.start(1);
    clks(20);
    fork mon.run(); join_none
    foreach (data[i]) if (i % 2 == 0) words.push_back(data[i] | (data[i + 1] << 8));
    first.push_back(words.size() - 1); for (int k = 0; k < 5; k++) first.push_back(words[k]);
    for (int k = 5; k < words.size(); k++) rest.push_back(words[k]);
    h.push(0, first);
    clks(200);
    h.wr1(REG_IRQ, 1 << 9);
    h.push(0, rest);
    wait_ns(words.size() * 16 * 100 + 5000);
    check_int("10BASE-T frames decoded", mon.nfr, 1);
    check_q("10BASE-T frame", mon.frames[0], data);
    check_int("10BASE-T receiver errors", mon.errors.size(), 0);
    if (mon.nfr == 1 && mon.frames[0] == data && mon.errors.size() == 0) cov.sample("eth10_frame");
    if (mon.idle_ns.size() == 1 && mon.idle_ns[0] >= 250 && mon.idle_ns[0] <= 450) cov.sample("eth10_tp_idl");
    mon.stopped = 1;
    h.stop(1);
  endtask
endclass

class test_eth10_link_pulses extends sys_base;
  `uvm_component_utils(test_eth10_link_pulses)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function real period_ns(); return 25.0; endfunction
  task body();
    eth_mon mon = new(ETH_TDP, ETH_TDN);
    int g = 99; real period = (3 + 8 * (g + 1)) * 100.0, p16 = (3 + 8 * (19999 + 1)) * 100.0e-9; bit wok = 1, pok = 1;
    h.load(0, $sformatf("sys_py.load(0, 'eth10_nlp', clkdiv=3, own=%0d, set_base=%0d, set_count=2)", (1 << ETH_TDP) | (1 << ETH_TDN), ETH_TDP));
    h.start(1);
    fork mon.run(); join_none
    h.push(0, '{g});
    wait_ns(4 * period + 2000);
    foreach (mon.pwidth[k]) if (mon.pwidth[k] != 100.0) wok = 0;
    for (int k = 1; k < mon.pstart.size(); k++) if (mon.pstart[k] - mon.pstart[k - 1] != period) pok = 0;
    check_true("link pulses seen", mon.pstart.size() >= 4, $sformatf("%0d", mon.pstart.size()));
    check_true("link pulse widths are 100 ns", wok);
    check_true("link pulse periods", pok);
    check_int("receiver errors", mon.errors.size(), 0);
    check_true("G = 19999 gives a period inside 16 +- 8 ms", p16 >= 8.0e-3 && p16 <= 24.0e-3);
    if (wok && mon.pstart.size() >= 4 && mon.errors.size() == 0) cov.sample("eth10_link_pulse");
    if (pok && mon.pstart.size() >= 4) cov.sample("eth10_link_interval");
    mon.stopped = 1;
    h.stop(1);
  endtask
endclass

function automatic bit fcs_ok(iq f);
  iq b; int unsigned got;
  if (f.size() <= 4) return 0;
  for (int i = 0; i < f.size() - 4; i++) b.push_back(f[i]);
  got = f[f.size() - 4] | (f[f.size() - 3] << 8) | (f[f.size() - 2] << 16) | (f[f.size() - 1] << 24);
  return got == crc32(b);
endfunction

class test_eth10_tx_buf extends sys_base;
  `uvm_component_utils(test_eth10_tx_buf)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function real period_ns(); return 25.0; endfunction
  task body();
    eth_mon mon = new(ETH_TDP, ETH_TDN);
    iq frames[2]; string bnames[2] = '{"eth10_buf_min_frame", "eth10_buf_max_frame"};
    h.load(0, $sformatf("sys_py.load(0, 'eth10_tx_buf', clkdiv=3, own=%0d, out_right=1, out_base=%0d, set_base=%0d, set_count=2, tx_mode=3, tx_diff=1, stuff_n=0)",
                        (1 << ETH_TDP) | (1 << ETH_TDN), ETH_TDP, ETH_TDP));
    h.stop(2);
    h.start(1);
    clks(20);
    fork mon.run(); join_none
    frames[0] = eth_frame("[0xFF]*6", "[2,0,0,0,0,1]", 16'h0800, "[(k * 7 + 3) & 0xFF for k in range(46)]");
    frames[1] = eth_frame("[0xFF]*6", "[2,0,0,0,0,1]", 16'h88B5, "[(k * 29 + 0x5A) & 0xFF for k in range(102)]");
    foreach (frames[i]) begin
      iq words = '{16'h5555, 16'h5555, 16'h5555, 16'hD555}, w2 = to_words(frames[i]); int n0 = mon.nfr;
      foreach (w2[k]) words.push_back(w2[k]);
      h.write_imem(1 << 8, words);
      h.push(0, '{words.size() - 1});
      wait_ns(words.size() * 16 * 100 + 5000);
      check_int({bnames[i], ": frames decoded"}, mon.nfr - n0, 1);
      check_q({bnames[i], ": frame"}, mon.frames[n0], frames[i]);
      check_true({bnames[i], ": frame check sequence"}, fcs_ok(mon.frames[n0]));
      if (mon.nfr - n0 == 1 && mon.frames[n0] == frames[i] && fcs_ok(mon.frames[n0])) cov.sample(bnames[i]);
    end
    check_int("10BASE-T receiver errors", mon.errors.size(), 0);
    mon.stopped = 1;
    h.stop(1);
  endtask
endclass

// Ethernet receive into the packet buffer (shared by the receive and loopback tests)
class eth_rx_base extends sys_base;
  `uvm_component_utils(eth_rx_base)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task load_rx(int eng, int div);
    h.load(eng, $sformatf("sys_py.load(%0d, 'eth10_rx_buf', clkdiv=%0d, own=0, in_base=%0d, in_right=1, out_right=1, out_base=12, tx_mode=3, rx_sync=1, rx_code=1, ev_en=1, ev_pol=1, ev_pin=%0d, ev_label='sof')",
                        eng, div, ETH_RDP, ETH_RDP));
  endtask
  // host side of eth10_rx_buf: word count, read the partner's memory, drop the preamble, find the frame
  // length whose check sequence is correct (an odd last byte arrives with a zero byte after it)
  task rx_frame(int eng, output iq frame, output bit pre_ok);
    iq n, words, raw, body;
    frame.delete(); pre_ok = 0;
    h.pop_wait(eng, 1, n);
    if (n.size() == 0) return;
    h.read_imem((eng ^ 1) << 8, n[0], words);
    foreach (words[k]) begin raw.push_back(words[k] & 8'hFF); raw.push_back(words[k] >> 8); end
    pre_ok = (raw.size() >= 8 && raw[0:7] == preamble());
    if (!pre_ok) return;
    for (int i = 8; i < raw.size(); i++) body.push_back(raw[i]);
    frame = body;
    if (fcs_ok(body)) return;
    void'(body.pop_back());
    if (fcs_ok(body)) frame = body;
  endtask
endclass

class test_eth10_rx_buf extends eth_rx_base;
  `uvm_component_utils(test_eth10_rx_buf)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task one(string bin, iq frame, real bit_ns);
    iq got, tx = preamble(); bit pre;
    foreach (frame[k]) tx.push_back(frame[k]);
    fork eth_send(ETH_RDP, ETH_RDN, tx, bit_ns); join_none
    rx_frame(0, got, pre);
    wait fork;
    check_true({bin, ": preamble and delimiter"}, pre);
    check_q({bin, ": frame bytes"}, got, frame);
    if (got == frame) cov.sample(bin);
    wait_ns(5000);
  endtask
  task body();
    string d = "[0xFF]*6", s = "[2,0,0,0,0,2]";
    bv.drive(ETH_RDP, 0); bv.drive(ETH_RDN, 0);
    load_rx(0, 4);
    h.stop(2);
    h.start(1);
    one("eth10_rx_min_frame", eth_frame(d, s, 16'h0800, "[(k * 7 + 3) & 0xFF for k in range(46)]"), 100.0);
    one("eth10_rx_odd_frame", eth_frame(d, s, 16'h0800, "[(k * 13 + 1) & 0xFF for k in range(47)]"), 100.0);
    one("eth10_rx_max_frame", eth_frame(d, s, 16'h88B5, "[(k * 29 + 0x5A) & 0xFF for k in range(102)]"), 100.0);
    one("eth10_rx_rate_fast", eth_frame(d, s, 16'h0800, "[0xFF, 0x00] * 23"), 99.0);
    one("eth10_rx_rate_slow", eth_frame(d, s, 16'h0800, "[0x0F, 0xF0] * 23"), 101.0);
    h.stop(1);
  endtask
endclass

// new: a frame with a corrupted check sequence, and a runt (shorter than the 64-byte minimum)
class test_eth10_rx_errors extends eth_rx_base;
  `uvm_component_utils(test_eth10_rx_errors)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    iq bad, runt, got, tx; bit pre;
    string d = "[0xFF]*6", s = "[2,0,0,0,0,2]";
    bv.drive(ETH_RDP, 0); bv.drive(ETH_RDN, 0);
    load_rx(0, 4);
    h.stop(2);
    h.start(1);
    bad = eth_frame(d, s, 16'h0800, "[(k * 11 + 5) & 0xFF for k in range(46)]", 1);
    tx = preamble(); foreach (bad[k]) tx.push_back(bad[k]);
    fork eth_send(ETH_RDP, ETH_RDN, tx); join_none
    rx_frame(0, got, pre);
    wait fork;
    check_true("bad FCS: bytes arrive", pre && got.size() >= bad.size() && got[0:bad.size() - 1] == bad);
    check_true("bad FCS: check sequence reported wrong", !fcs_ok(got) && !fcs_ok(bad));
    if (pre && !fcs_ok(got)) cov.sample("eth10_rx_bad_fcs");
    wait_ns(5000);
    runt = eth_frame(d, s, 16'h0800, "[1, 2, 3, 4, 5, 6]");
    tx = preamble(); foreach (runt[k]) tx.push_back(runt[k]);
    fork eth_send(ETH_RDP, ETH_RDN, tx); join_none
    rx_frame(0, got, pre);
    wait fork;
    check_q("runt frame received intact", got, runt);
    check_true("runt frame is shorter than 64 bytes", got.size() < 64);
    if (got == runt && got.size() < 64) cov.sample("eth10_rx_runt");
    h.stop(1);
  endtask
endclass

class test_eth10_loopback extends eth_rx_base;
  `uvm_component_utils(test_eth10_loopback)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  bit wire_on = 1;
  task wire_pair();
    while (wire_on) begin bv.drive(ETH_RDP, line(ETH_TDP)); bv.drive(ETH_RDN, line(ETH_TDN)); @(bv.lines); end
  endtask
  task body();
    iq frame, data = preamble(), words, got; bit pre;
    fork wire_pair(); join_none
    h.load(0, $sformatf("sys_py.load(0, 'eth10_tx_buf', clkdiv=4, own=%0d, out_right=1, out_base=%0d, set_base=%0d, set_count=2, tx_mode=3, tx_diff=1, stuff_n=0)",
                        (1 << ETH_TDP) | (1 << ETH_TDN), ETH_TDP, ETH_TDP));
    load_rx(2, 4);
    h.stop(10);
    h.start(5);
    frame = eth_frame("[2,0,0,0,0,2]", "[2,0,0,0,0,1]", 16'h0800, "[(k * 5 + 9) & 0xFF for k in range(60)]");
    foreach (frame[k]) data.push_back(frame[k]);
    words = to_words(data);
    h.write_imem(1 << 8, words);
    h.push(0, '{words.size() - 1});
    rx_frame(2, got, pre);
    check_q("frame received by engine 2", got, frame);
    if (got == frame) cov.sample("eth10_loopback");
    wire_on = 0;
    h.stop(5);
  endtask
endclass
