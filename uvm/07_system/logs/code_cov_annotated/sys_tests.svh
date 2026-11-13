//      // verilator_coverage annotation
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
        
 000020 string BINS[$] = '{"usb_ls_tx_data0", "usb_ls_tx_data1_stuffing", "usb_ls_tx_eop", "usb_ls_rx_even", "usb_ls_rx_odd_stuffing",
 000020   "usb_ls_rx_handshake", "usb_ls_rx_bad_crc", "usb_ls_rx_rate_fast", "usb_ls_rx_rate_slow",
 000020   "eth10_frame", "eth10_tp_idl", "eth10_link_pulse", "eth10_link_interval", "eth10_buf_min_frame",
 000020   "eth10_buf_max_frame", "eth10_rx_min_frame", "eth10_rx_odd_frame", "eth10_rx_max_frame", "eth10_rx_rate_fast",
 000020   "eth10_rx_rate_slow", "eth10_loopback", "uart_tx_115200", "uart_tx_1M", "uart_rx_115200", "uart_rx_1M", "uart_rx_framing_error",
 000020   "uart_concurrent", "spi_mode0", "spi_mode1", "spi_mode2", "spi_mode3",
 000020   "i2c_100k", "i2c_400k", "i2c_stretch", "i2c_nack_addr", "i2c_repeated_start",
 000020   "spi_target", "spi_target_filler", "spi_target_rearm", "spi_target_abort", "i2c_stop_after_nack", "uart_autobaud",
 000020   "ps2_rx", "ps2_bad_parity_seen", "ws2812", "jtag_idcode", "jtag_bypass",
          // new in the UVM bench
 000020   "uart_rx_break", "eth10_rx_bad_fcs", "eth10_rx_runt", "usb_ls_tx_bad_pid_rejected"};
        
 000014 function automatic iq q3(int a, int b, int c); iq r; r.push_back(a); r.push_back(b); r.push_back(c); return r; endfunction
        
        class sys_base extends uvm_test;
%000000   `uvm_component_utils(sys_base)
          host_agent h;
 000020   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000034   virtual function real period_ns(); return 20.0; endfunction
 000019   virtual function int od_mask(); return 0; endfunction
%000000   virtual task body(); endtask
        
 000020   function void build_phase(uvm_phase phase);
~000020     if (!uvm_config_db#(virtual sys_if)::get(this, "", "vif", bv)) `uvm_fatal("TEST", "no vif")
 000020     cov = new("system");
~001020     foreach (BINS[k]) cov.add_bin(BINS[k]);
          endfunction
        
 000020   task run_phase(uvm_phase phase);
 000020     int e;
 000020     phase.raise_objection(this);
 000020     bv.half_ns = period_ns() / 2;
 000020     f_clk_hz = 1.0e9 / period_ns();
 000020     bv.open_drain = od_mask();
 000020     bv.rst_n = 0;
 000020     clks(5); @(negedge bv.clk); bv.rst_n = 1; clks(4);
 000020     py("import sys, os\nsys.path.insert(0, os.environ['PEMU_ROOT'] + '/uvm/07_system')\nimport sys_py\n");
 000020     h = new();
 000020     body();
 000020     h.host_err(e);
 000020     check_int("HOST_ERR (no FIFO overflow or underflow by the host)", e, 0);
 000020     phase.drop_objection(this);
          endtask
        
 000020   function void report_phase(uvm_phase phase);
~000020     `uvm_info("SB", $sformatf("checks=%0d mismatches=%0d", n_checks, n_err), UVM_LOW)
~000020     `uvm_info("COV", $sformatf("functional coverage = %0.1f%%%s", cov.percent(), cov.report()), UVM_LOW)
          endfunction
        
          // ---- program loaders (same configurations as the cocotb tests) ----
 000003   task load_uart_tx(int eng, int baud, int origin = 0);
 000003     iq d = ints(py_eval_str($sformatf("sys_py.div_frac(%0d, 8 * %0d)", int'(f_clk_hz), baud)));
 000003     h.load(eng, $sformatf("sys_py.load(%0d, 'uart_tx', origin=%0d, clkdiv=%0d, clkfrac=%0d, own=%0d, out_right=1, out_base=%0d, set_base=%0d, set_count=1)",
 000003                           eng, origin, d[0], d[1], 1 << TX, TX, TX));
          endtask
 000004   task load_uart_rx(int eng, int baud, int origin = 0);
 000004     iq d = ints(py_eval_str($sformatf("sys_py.div_frac(%0d, 8 * %0d)", int'(f_clk_hz), baud)));
 000004     h.load(eng, $sformatf("sys_py.load(%0d, 'uart_rx', origin=%0d, clkdiv=%0d, clkfrac=%0d, own=0, in_right=1, in_base=%0d, jmp_pin=%0d)",
 000004                           eng, origin, d[0], d[1], RX, RX));
          endtask
        endclass
        
        // ---------------- UART ----------------
        class test_uart_tx extends sys_base;
~000002   `uvm_component_utils(test_uart_tx)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000001   task body();
 000001     int bauds[2] = '{115200, 1000000};
 000001     string bnames[2] = '{"uart_tx_115200", "uart_tx_1M"};
 000001     iq data = '{8'h00, 8'hFF, 8'h55, 8'hA3, 8'h7E, 8'h81};
 000002     foreach (bauds[i]) begin
 000002       uart_mon mon = new(TX, bauds[i]);
 000002       fork mon.run(); join_none
 000002       load_uart_tx(0, bauds[i]);
 000002       h.start(1);
 000002       h.push_flow(0, data);
 000002       wait_ns($floor(1.0e9 / bauds[i] * 10 * (data.size() + 2)));
 000002       check_q($sformatf("UART TX %0d bytes", bauds[i]), mon.bytes, data);
 000002       check_int($sformatf("UART TX %0d errors", bauds[i]), mon.errors.size(), 0);
~000002       if (mon.bytes == data) cov.sample(bnames[i]);
 000002       mon.stopped = 1;
 000002       h.stop(1);
            end
          endtask
        endclass
        
        class test_uart_rx extends sys_base;
~000002   `uvm_component_utils(test_uart_rx)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000001   task body();
 000001     int bauds[2] = '{115200, 1000000};
 000001     string bnames[2] = '{"uart_rx_115200", "uart_rx_1M"};
 000001     iq data = '{8'h31, 8'hC4, 8'h00, 8'hFF}, got; int irq;
 000001     bv.drive(RX, 1);
 000002     foreach (bauds[i]) begin
 000002       load_uart_rx(1, bauds[i]);
 000002       h.start(2);
 000002       uart_send(RX, data, bauds[i]);
 000002       h.pop_wait(1, data.size(), got);
 000002       check_q($sformatf("UART RX %0d", bauds[i]), got, data);
~000002       if (got == data) cov.sample(bnames[i]);
            end
            // framing error: stop bit low -> IRQ flag 0, byte dropped, receiver recovers
 000001     uart_send(RX, '{8'h5A}, 1000000, 1, 0);
 000001     wait_ns(3000);
 000001     h.rd1(REG_IRQ, irq);
 000001     check_int("framing error flag", irq & 1, 1);
 000001     h.wr1(REG_IRQ, 1);
 000001     uart_send(RX, '{8'h77}, 1000000);
 000001     h.pop_wait(1, 1, got);
 000001     check_q("byte after framing error", got, '{8'h77});
~000001     if ((irq & 1) && eq(got, '{8'h77})) cov.sample("uart_rx_framing_error");
          endtask
        endclass
        
        // new: a break (line held low for 20 bit times) gives one framing error, no byte, and the receiver recovers
        class test_uart_rx_break extends sys_base;
~000002   `uvm_component_utils(test_uart_rx_break)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000001   task body();
 000001     iq got; int irq, st;
 000001     bv.drive(RX, 1);
 000001     load_uart_rx(1, 1000000);
 000001     h.start(2);
 000001     uart_send(RX, '{}, 1000000, 1, 1, 20);
 000001     wait_ns(3000);
 000001     h.rd1(REG_IRQ, irq);
 000001     check_int("break: framing error flag", irq & 1, 1);
 000001     h.rd1(REG_STATUS, st);
 000001     check_int("break: no byte delivered", (st >> 5) & 1, 0);
 000001     h.wr1(REG_IRQ, 1);
 000001     uart_send(RX, '{8'h77, 8'h12}, 1000000);
 000001     h.pop_wait(1, 2, got);
 000001     check_q("bytes after the break", got, '{8'h77, 8'h12});
~000001     if ((irq & 1) && eq(got, '{8'h77, 8'h12})) cov.sample("uart_rx_break");
          endtask
        endclass
        
        class test_uart_concurrent_loopback extends sys_base;
~000002   `uvm_component_utils(test_uart_concurrent_loopback)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000001   bit wire_on = 1;
 011322   task wire_tx_rx(); while (wire_on) begin bv.drive(RX, line(TX)); wait_ns(20); end endtask
 000001   task body();
 000001     iq data = '{8'h10, 8'h20, 8'h30, 8'hFE}, got;
 000001     bv.drive(RX, 1);
 000001     fork wire_tx_rx(); join_none
 000001     load_uart_tx(0, 1000000, 0);
 000001     load_uart_rx(1, 1000000, 8);
 000001     h.start(3);
 000001     h.push_flow(0, data);
 000001     h.pop_wait(1, data.size(), got);
 000001     check_q("looped bytes", got, data);
~000001     if (got == data) cov.sample("uart_concurrent");
 000001     wire_on = 0;
          endtask
        endclass
        
        class test_uart_autobaud extends sys_base;
~000002   `uvm_component_utils(test_uart_autobaud)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000001   task body();
 000001     int baud = 76800, div; real true_clocks = f_clk_hz / baud; iq m, data = '{8'h12, 8'hEF, 8'h80}, got;
 000001     bv.drive(RX, 1);
 000001     h.load(1, $sformatf("sys_py.load(1, 'uart_autobaud', own=0, in_base=%0d)", RX));
 000001     h.start(2);
 000001     uart_send(RX, '{8'h55}, baud);
 000001     h.pop_wait(1, 1, m);
 000001     check_true("measured bit time within 1.5 clocks", m.size() == 1 && (m[0] - true_clocks <= 1.5) && (true_clocks - m[0] <= 1.5),
 000001                $sformatf("measured %0d, true %0.2f", m.size() ? m[0] : -1, true_clocks));
 000001     div = $rtoi(m[0] / 8.0 + 0.5) - 1;
 000001     h.load(1, $sformatf("sys_py.load(1, 'uart_rx', clkdiv=%0d, own=0, in_right=1, in_base=%0d, jmp_pin=%0d)", div, RX, RX));
 000001     h.start(2);
 000001     uart_send(RX, data, baud);
 000001     h.pop_wait(1, data.size(), got);
 000001     check_q("bytes at the measured baud", got, data);
~000001     if (got == data) cov.sample("uart_autobaud");
~000001     `uvm_info("AUTOBAUD", $sformatf("measured %0d clocks per bit (true %0.2f), CLKDIV %0d", m[0], true_clocks, div), UVM_LOW)
          endtask
        endclass
        
        // ---------------- SPI ----------------
        class test_spi_modes extends sys_base;
~000002   `uvm_component_utils(test_spi_modes)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000001   task body();
 000001     iq frame = '{8'h9F, 8'h00, 8'h5A}, resp = '{8'h3C, 8'hA5, 8'h96}, got, w;
 000001     int div = py_eval_int($sformatf("sys_py.div_only(%0d, 4 * 2500000)", int'(f_clk_hz)));
 000004     for (int mode = 0; mode < 4; mode++) begin
 000004       spi_periph dev = new(SCK, MOSI, MISO, CS, mode, resp);
 000004       fork dev.run(); join_none
 000004       h.load(2, $sformatf("sys_py.load(2, 'spi_controller_mode%0d', origin=16, clkdiv=%0d, own=%0d, side_base=%0d, out_base=%0d, in_base=%0d, set_base=%0d, set_count=1, out_right=0, pull_thresh=8, in_right=0)",
 000004                           mode, div, (1 << SCK) | (1 << MOSI) | (1 << CS), SCK, MOSI, MISO, CS));
 000004       h.start(4);
 000004       w = '{2}; w.push_back(frame[0]); w.push_back(frame[1]); w.push_back(frame[2]);
 000004       h.push_flow(2, w);
 000004       wait_ns(20000);
 000004       h.pop(2, 3, got);
 000004       check_q($sformatf("mode %0d MOSI bytes at the device", mode), dev.last_frame, frame);
 000004       check_q($sformatf("mode %0d MISO bytes at the host", mode), got, resp);
 000004       check_int($sformatf("mode %0d device errors", mode), dev.errors.size(), 0);
~000004       if (got == resp && dev.last_frame == frame) cov.sample($sformatf("spi_mode%0d", mode));
 000004       h.stop(4);
 000004       dev.stop();
            end
          endtask
        endclass
        
        class test_spi_target extends sys_base;
~000002   `uvm_component_utils(test_spi_target)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000001   task body();
 000001     spi_ctl ctl = new(T_SCK, T_MOSI, T_MISO, T_CS, 500.0);
 000001     iq got, rx, part;
 000001     h.load(0, $sformatf("sys_py.load(0, 'spi_target_mode0', own=%0d, in_base=%0d, out_base=%0d, out_count=1, out_right=0, pull_thresh=8, in_right=0, ev_en=1, ev_pol=1, ev_pin=%0d, ev_label='start')",
 000001                         1 << T_MISO, T_MOSI, T_MISO, T_CS));
 000001     h.start(1);
 000001     h.push_flow(0, q3(8'hC3, 8'h5A, 8'h01));
 000001     ctl.frame('{8'h9F, 8'h10, 8'h20, 8'h30}, got);
 000001     check_q("MISO from the device", got, '{8'hC3, 8'h5A, 8'h01, 8'hFF});
 000001     h.pop_wait(0, 4, rx);
 000001     check_q("MOSI bytes seen by the device", rx, '{8'h9F, 8'h10, 8'h20, 8'h30});
~000001     if (eq(rx, '{8'h9F, 8'h10, 8'h20, 8'h30}) && eq(got[0:2], '{8'hC3, 8'h5A, 8'h01})) cov.sample("spi_target");
~000001     if (got.size() == 4 && got[3] == 8'hFF) cov.sample("spi_target_filler");
 000001     h.push_flow(0, '{8'h77});
 000001     ctl.frame('{8'hAB}, got);
 000001     check_q("second frame MISO", got, '{8'h77});
 000001     h.pop_wait(0, 1, rx); check_q("second frame MOSI", rx, '{8'hAB});
 000001     h.push_flow(0, '{8'h5A});
 000001     ctl.frame('{8'h99}, got);
 000001     check_q("third frame MISO (event re-armed)", got, '{8'h5A});
 000001     h.pop_wait(0, 1, rx); check_q("third frame MOSI", rx, '{8'h99});
~000001     if (eq(got, '{8'h5A})) cov.sample("spi_target_rearm");
            // aborted frame: CS rises in the middle of the second byte
 000001     h.push_flow(0, '{8'h11, 8'h22});
 000001     ctl.frame('{8'hC0, 8'hDE}, part, 12);
 000001     check_int("aborted frame first reply byte", part[0], 8'h11);
 000001     h.pop_wait(0, 1, rx); check_q("aborted frame: only whole MOSI bytes delivered", rx, '{8'hC0});
 000001     h.push_flow(0, '{8'h5A});
 000001     ctl.frame('{8'h99}, got);
 000001     check_q("frame after an aborted frame starts clean", got, '{8'h5A});
 000001     h.pop_wait(0, 1, rx); check_q("frame after an aborted frame MOSI", rx, '{8'h99});
~000001     if (eq(got, '{8'h5A})) cov.sample("spi_target_abort");
          endtask
        endclass
        
        // ---------------- I2C ----------------
        class test_i2c_eeprom extends sys_base;
~000002   `uvm_component_utils(test_i2c_eeprom)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000001   function int od_mask(); return (1 << SDA) | (1 << SCL); endfunction
 000035   function int c(string kind, int arg = 0); return py_eval_int($sformatf("sys_py.i2c('%s', %0d)", kind, arg)); endfunction
 000001   task body();
 000001     int fs[2] = '{100000, 400000}; real st[2] = '{0.0, 3000.0}; string bnames[2] = '{"i2c_100k", "i2c_400k"};
 000002     foreach (fs[i]) begin
 000002       i2c_eeprom dev = new(SDA, SCL, 8'h50, st[i]);
 000002       iq acks, got, w, nack;
 000002       int div = py_eval_int($sformatf("sys_py.div_only(%0d, 8 * %0d)", int'(f_clk_hz), fs[i]));
 000002       fork dev.run(); join_none
 000002       h.load(0, $sformatf("sys_py.load(0, 'i2c_controller', origin=0, clkdiv=%0d, own=%0d, out_base=%0d, set_base=%0d, set_count=1, in_base=%0d, side_base=%0d, side_dir=1, out_right=0, in_right=0)",
 000002                           div, (1 << SDA) | (1 << SCL), SDA, SDA, SDA, SCL));
 000002       h.start(1);
 000002       h.push_flow(0, q3(c("start"), c("write", 8'h50 << 1), c("write", 8'h10)));
 000002       w = q3(c("write", 8'hDE), c("write", 8'hAD), c("write", 8'h42)); w.push_back(c("stop"));
 000002       h.push_flow(0, w);
 000002       h.pop_wait(0, 5, acks);
 000002       check_q($sformatf("%0d Hz write ACKs", fs[i]), acks, '{0, 0, 0, 0, 0});
 000002       check_q($sformatf("%0d Hz EEPROM contents", fs[i]), q3(dev.mem[8'h10], dev.mem[8'h11], dev.mem[8'h12]), '{8'hDE, 8'hAD, 8'h42});
 000002       w = q3(c("start"), c("write", 8'h50 << 1), c("write", 8'h10)); w.push_back(c("rstart"));
 000002       h.push_flow(0, w);
 000002       h.push_flow(0, q3(c("write", (8'h50 << 1) | 1), c("read", 1), c("read", 1)));
 000002       w = '{}; w.push_back(c("read", 0)); w.push_back(c("stop"));
 000002       h.push_flow(0, w);
 000002       h.pop_wait(0, 6, got);
 000002       check_q($sformatf("%0d Hz read", fs[i]), got, '{0, 0, 0, 8'hDE, 8'hAD, 8'h42});
~000002       if (eq(got, '{0, 0, 0, 8'hDE, 8'hAD, 8'h42})) cov.sample(bnames[i]);
~000030       foreach (dev.log[k]) if (k > 0 && dev.log[k] == "S") cov.sample("i2c_repeated_start");
 000001       if (st[i] > 0 && got.size() == 6 && eq(got[3:5], '{8'hDE, 8'hAD, 8'h42})) cov.sample("i2c_stretch");
 000001       if (fs[i] == 100000) begin
 000001         h.push_flow(0, q3(c("start"), c("write", 8'h23 << 1), c("stop")));
 000001         h.pop_wait(0, 1, nack);
 000001         check_q("NACK on wrong address", nack, '{1});
~000001         if (eq(nack, '{1})) cov.sample("i2c_nack_addr");
 000001         wait_ns(1.0e9 / fs[i] * 4);
 000001         check_int("bus released (STOP) after the NACK", {line(SDA), line(SCL)}, 2'b11);
 000001         check_true("target saw STOP after the NACK", dev.log.size() > 0 && dev.log[$] == "P",
 000001                    dev.log.size() > 0 ? dev.log[$] : "no log");
~000001         if (dev.log.size() > 0 && dev.log[$] == "P") cov.sample("i2c_stop_after_nack");
              end
 000002       h.stop(1);
 000002       dev.stop();
            end
          endtask
        endclass
        
        // ---------------- PS/2, WS2812, JTAG ----------------
        class test_ps2_rx extends sys_base;
~000002   `uvm_component_utils(test_ps2_rx)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000001   task body();
 000001     iq keys = q3(8'h1C, 8'hF0, 8'h1C), frames, dec; bit ok[4];
 000001     bv.drive(PS2_DATA, 1); bv.drive(PS2_CLK, 1);
 000001     h.load(2, $sformatf("sys_py.load(2, 'ps2_rx', own=0, in_base=%0d, in_right=1)", PS2_DATA));
 000001     h.start(4);
~000003     foreach (keys[k]) ps2_send(PS2_DATA, PS2_CLK, keys[k]);
 000001     ps2_send(PS2_DATA, PS2_CLK, 8'h5A, 60000.0, 1);
 000001     h.pop_wait(2, 4, frames);
 000004     foreach (frames[k]) begin
 000004       int f = frames[k];
 000004       dec.push_back((f >> 1) & 8'hFF);
 000004       ok[k] = ((f & 1) == 0) && (((f >> 10) & 1) == 1) && (($countones(f & 10'h3FE) & 1) == 1);
            end
 000001     keys.push_back(8'h5A);
 000001     check_q("PS/2 data", dec, keys);
 000001     check_true("frame checks (last has bad parity)", ok[0] && ok[1] && ok[2] && !ok[3]);
~000001     if (dec.size() >= 3 && dec[0:2] == keys[0:2]) cov.sample("ps2_rx");
~000001     if (frames.size() == 4 && !ok[3]) cov.sample("ps2_bad_parity_seen");
          endtask
        endclass
        
        class test_ws2812 extends sys_base;
~000002   `uvm_component_utils(test_ws2812)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000001   task body();
 000001     ws2812_mon mon = new(LED);
 000001     iq f1 = '{8'hFF, 8'h00, 8'h80, 8'h01, 8'h55, 8'hAA, 8'h0F, 8'hF0, 8'h3C}, f2 = q3(8'h12, 8'h34, 8'h56);
 000001     int div = py_eval_int($sformatf("sys_py.div_only(%0d, 1.0 / 120e-9)", int'(f_clk_hz)));
 000001     fork mon.run(); join_none
 000001     h.load(3, $sformatf("sys_py.load(3, 'ws2812', clkdiv=%0d, own=%0d, side_base=%0d, autopull=1, out_right=0, pull_thresh=8)", div, 1 << LED, LED));
 000001     h.start(8);
 000001     h.push_flow(3, f1);
 000001     wait_ns(80000);
 000001     h.push_flow(3, f2);
 000001     wait_ns(60000);
 000001     check_q("LED frame 1", mon.frames[0], f1);
 000001     check_q("LED frame 2", mon.frames[1], f2);
 000001     check_int("timing errors", mon.errors.size(), 0);
~000001     if (mon.frames[0] == f1 && mon.frames[1] == f2 && mon.errors.size() == 0) cov.sample("ws2812");
 000001     mon.stopped = 1;
          endtask
        endclass
        
        class test_jtag extends sys_base;
~000002   `uvm_component_utils(test_jtag)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000001   task body();
 000001     jtag_tap tap = new(TCK, TMS, TDI, TDO, 32'h1BA00477);
 000001     iq w, got; longint idc; string shifted;
 000001     int div = py_eval_int($sformatf("sys_py.div_only(%0d, 4 * 1000000)", int'(f_clk_hz)));
 000001     fork tap.run(); join_none
 000001     h.load(0, $sformatf("sys_py.load(0, 'jtag', clkdiv=%0d, own=%0d, out_base=%0d, side_base=%0d, in_base=%0d, autopull=1, out_right=1, pull_thresh=0, autopush=1, in_right=1, push_thresh=8)",
 000001                         div, (1 << TDI) | (1 << TMS) | (1 << TCK), TDI, TCK, TDO));
 000001     h.start(1);
 000001     w = ints(py_eval_str("sys_py.jtag_idcode_words()"));
 000001     h.push_flow(0, w);
 000001     h.pop_wait(0, w.size(), got);
 000001     idc = py_eval_int({"sys_py.jtag_idcode_decode('", join_ints(got), "')"});
 000001     check_int("IDCODE", idc, 32'h1BA00477);
~000001     if (idc == 32'h1BA00477) cov.sample("jtag_idcode");
 000001     w = ints(py_eval_str("sys_py.jtag_bypass_words([1, 0, 1, 1, 0, 0, 1, 0])"));
 000001     h.push_flow(0, w);
 000001     h.pop_wait(0, w.size(), got);
 000001     shifted = py_eval_str({"sys_py.jtag_bypass_decode('", join_ints(got), "')"});
 000001     check_q("BYPASS: TDO is TDI delayed by one clock", ints(shifted), '{0, 1, 0, 1, 1, 0, 0, 1, 0});
~000001     if (eq(ints(shifted), '{0, 1, 0, 1, 1, 0, 0, 1, 0})) cov.sample("jtag_bypass");
 000001     tap.stopped = 1;
          endtask
        endclass
        
        // ---------------- low-speed USB ----------------
        class test_usb_ls_tx extends sys_base;
~000002   `uvm_component_utils(test_usb_ls_tx)
 000002   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003   task send_packet(int pid, iq data);
 000003     iq padded = data, w;
~000003     if (data.size() % 2) padded.push_back(0);
 000003     w.push_back(data.size() - 1); w.push_back((pid << 8) | 8'h80);
 000008     for (int i = 0; i < padded.size(); i += 2) w.push_back(padded[i] | (padded[i + 1] << 8));
 000003     h.push_flow(0, w);
 000003     wait_ns($floor(1.0e9 / 1.5e6 * (8 * (data.size() + 4) * 7 / 6 + 6)) + 20000);
          endtask
 000001   task body();
 000001     usb_mon mon = new(USB_DP, USB_DM);
 000001     iq d0 = '{1, 2, 3, 4, 5, 6, 7, 8}, d1 = '{8'hFF, 8'hFF, 8'h7E, 8'h3F, 8'h00, 8'hFF}, e0, e1;
 000001     iq df = ints(py_eval_str($sformatf("sys_py.div_frac(%0d, 1.5e6)", int'(f_clk_hz))));
 000001     fork mon.run(); join_none
 000001     h.load(0, $sformatf("sys_py.load(0, 'usb_ls_tx', clkdiv=%0d, clkfrac=%0d, own=%0d, out_right=1, autopull=1, out_base=%0d, set_base=%0d, set_count=2, tx_mode=2, tx_diff=1, stuff_n=6, stuff_any=0, crc_on_out=1, poly=0xA001)",
 000001                         df[0], df[1], (1 << USB_DP) | (1 << USB_DM), USB_DP, USB_DP));
 000001     h.start(1);
 000001     send_packet(8'hC3, d0);
 000001     send_packet(8'h4B, d1);
 000008     e0 = '{8'hC3}; foreach (d0[k]) e0.push_back(d0[k]);
 000006     e1 = '{8'h4B}; foreach (d1[k]) e1.push_back(d1[k]);
 000001     check_int("USB packets decoded", mon.npk, 2);
 000001     check_q("USB packet 1 (DATA0)", mon.packets[0], e0);
 000001     check_q("USB packet 2 (DATA1, stuffing)", mon.packets[1], e1);
 000001     check_int("USB receiver errors", mon.errors.size(), 0);
~000001     if (mon.packets[0] == e0) cov.sample("usb_ls_tx_data0");
~000001     if (mon.packets[1] == e1) cov.sample("usb_ls_tx_data1_stuffing");
~000001     if (mon.npk == 2 && mon.errors.size() == 0) cov.sample("usb_ls_tx_eop");
 000001     mon.stopped = 1;
 000001     h.stop(1);
          endtask
        endclass
        
        class test_usb_ls_rx extends sys_base;
~000002   `uvm_component_utils(test_usb_ls_rx)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
          // host side of usb_ls_rx: pop words until IRQ flag 0 (packet complete) is set and the FIFO is empty
 000006   task collect(output iq words);
 000006     bit done = 0; int st, irq; iq one;
 000006     words.delete();
 000053     for (int k = 0; k < 2000; k++) begin
 000053       h.rd1(REG_STATUS, st);
 000037       if ((st >> 4) & 1) begin h.pop(0, 1, one); words.push_back(one[0]); end
~000016       else if (done) break;
 000016       else begin h.rd1(REG_IRQ, irq); done = irq & 1; end
            end
 000006     h.wr1(REG_IRQ, 1);
          endtask
 000006   task one_case(string bin, int pid, iq data, real rate, bit bad);
 000006     iq words, bytes, exp; int crc, head, odd, rcrc;
 000006     fork usb_send(USB_DP, USB_DM, pid, data, rate, bad); join_none
 000006     collect(words);
 000006     wait fork;
~000006     if (words.size() < 3) begin check_true({bin, ": packet words"}, 0, $sformatf("%0d words", words.size())); return; end
 000006     head = words[0]; odd = words[words.size() - 2]; rcrc = words[words.size() - 1];
 000019     for (int i = 1; i < words.size() - 2; i++) begin bytes.push_back(words[i] & 8'hFF); bytes.push_back(words[i] >> 8); end
 000004     if (odd == 8) void'(bytes.pop_back());
 000006     exp = data;
 000005     if ((pid & 3) == 3) begin crc = usb_crc16(data) ^ (bad ? 1 : 0); exp.push_back(crc & 8'hFF); exp.push_back(crc >> 8); end
 000006     check_int({bin, ": PID"}, head >> 8, pid);
 000006     check_int({bin, ": SYNC"}, head & 8'hFF, 8'h80);
 000006     check_q({bin, ": bytes"}, bytes, exp);
 000005     if (bad) check_true({bin, ": CRC16 residue shows the error"}, rcrc != 16'hB001);
 000005     else check_int({bin, ": CRC16 register"}, rcrc, ((pid & 3) == 3) ? 16'hB001 : 16'hFFFF);
~000006     if ((head >> 8) == pid && bytes == exp && (bad ? rcrc != 16'hB001 : rcrc == (((pid & 3) == 3) ? 16'hB001 : 16'hFFFF)))
 000006       cov.sample(bin);
 000006     wait_ns(10000);
          endtask
 000001   task body();
 000001     iq df = ints(py_eval_str($sformatf("sys_py.div_frac(%0d, 1.5e6)", int'(f_clk_hz))));
 000001     bv.drive(USB_DP, 0); bv.drive(USB_DM, 1);
 000001     h.load(0, $sformatf("sys_py.load(0, 'usb_ls_rx', clkdiv=%0d, clkfrac=%0d, own=0, in_base=%0d, in_right=1, out_right=1, out_base=12, autopush=1, tx_mode=2, stuff_n=6, stuff_any=0, rx_sync=1, rx_code=1, crc_on_in=1, poly=0xA001, ev_en=1, ev_pol=1, ev_pin=%0d, ev_label='sop')",
 000001                         df[0], df[1], USB_DP, USB_DP));
 000001     h.start(1);
 000001     wait_ns(5000);
 000001     one_case("usb_ls_rx_even", 8'hC3, '{1, 2, 3, 4, 5, 6, 7, 8}, 1.5e6, 0);
 000001     one_case("usb_ls_rx_odd_stuffing", 8'h4B, '{8'hFF, 8'hFF, 8'h7E, 8'h3F, 8'h00}, 1.5e6, 0);
 000001     one_case("usb_ls_rx_handshake", 8'hD2, '{}, 1.5e6, 0);
 000001     one_case("usb_ls_rx_bad_crc", 8'hC3, '{8'hA5, 8'h5A}, 1.5e6, 1);
 000001     one_case("usb_ls_rx_rate_fast", 8'h4B, '{8'h00, 8'hFF, 8'h80, 8'h7F, 8'h55}, 1.5e6 * 1.015, 0);
 000001     one_case("usb_ls_rx_rate_slow", 8'hC3, '{8'hFE, 8'h01, 8'hAA, 8'hFF, 8'hFF, 8'h3C}, 1.5e6 * 0.985, 0);
 000001     h.stop(1);
          endtask
        endclass
        
        // new: a packet whose PID check nibble is wrong must be rejected by the receiver model (sent by the chip)
        class test_usb_ls_tx_bad_pid extends test_usb_ls_tx;
~000002   `uvm_component_utils(test_usb_ls_tx_bad_pid)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000001   task body();
 000001     usb_mon mon = new(USB_DP, USB_DM);
 000001     iq df = ints(py_eval_str($sformatf("sys_py.div_frac(%0d, 1.5e6)", int'(f_clk_hz))));
 000001     bit seen = 0;
 000001     fork mon.run(); join_none
 000001     h.load(0, $sformatf("sys_py.load(0, 'usb_ls_tx', clkdiv=%0d, clkfrac=%0d, own=%0d, out_right=1, autopull=1, out_base=%0d, set_base=%0d, set_count=2, tx_mode=2, tx_diff=1, stuff_n=6, stuff_any=0, crc_on_out=1, poly=0xA001)",
 000001                         df[0], df[1], (1 << USB_DP) | (1 << USB_DM), USB_DP, USB_DP));
 000001     h.start(1);
 000001     send_packet(8'hC4, '{1, 2});                // PID C4: check nibble does not match
~000001     foreach (mon.errors[k]) if (mon.errors[k].substr(0, 15) == "PID check nibble") seen = 1;
 000001     check_true("bad PID check nibble reported by the receiver model", seen);
~000001     if (seen) cov.sample("usb_ls_tx_bad_pid_rejected");
 000001     mon.stopped = 1;
 000001     h.stop(1);
          endtask
        endclass
        
        // ---------------- 10BASE-T ----------------
 000112 function automatic iq preamble(); iq p; repeat (7) p.push_back(8'h55); p.push_back(8'hD5); return p; endfunction
 000010 function automatic iq eth_frame(string dst, string src, int etype, string payload, bit bad = 0);
 000010   return ints(py_eval_str($sformatf("sys_py.eth_frame(%s, %s, 0x%0h, %s, %0d)", dst, src, etype, payload, bad)));
        endfunction
 000135 function automatic iq to_words(iq b); iq w; for (int i = 0; i < b.size(); i += 2) w.push_back(b[i] | ((i + 1 < b.size() ? b[i + 1] : 0) << 8)); return w; endfunction
        
        class test_eth10_tx extends sys_base;
~000002   `uvm_component_utils(test_eth10_tx)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000002   function real period_ns(); return 25.0; endfunction
 000001   task body();
 000001     eth_mon mon = new(ETH_TDP, ETH_TDN);
 000001     iq data = '{8'hFF, 8'h00, 8'hA5, 8'h3C, 8'h12, 8'h34}, words = '{16'h5555, 16'h5555, 16'h5555, 16'hD555}, first, rest;
 000001     h.load(0, $sformatf("sys_py.load(0, 'eth10_tx', clkdiv=3, own=%0d, out_right=1, autopull=1, out_base=%0d, set_base=%0d, set_count=2, tx_mode=3, tx_diff=1, stuff_n=0)",
 000001                         (1 << ETH_TDP) | (1 << ETH_TDN), ETH_TDP, ETH_TDP));
 000001     h.start(1);
 000001     clks(20);
 000001     fork mon.run(); join_none
 000006     foreach (data[i]) if (i % 2 == 0) words.push_back(data[i] | (data[i + 1] << 8));
 000005     first.push_back(words.size() - 1); for (int k = 0; k < 5; k++) first.push_back(words[k]);
 000002     for (int k = 5; k < words.size(); k++) rest.push_back(words[k]);
 000001     h.push(0, first);
 000001     clks(200);
 000001     h.wr1(REG_IRQ, 1 << 9);
 000001     h.push(0, rest);
 000001     wait_ns(words.size() * 16 * 100 + 5000);
 000001     check_int("10BASE-T frames decoded", mon.nfr, 1);
 000001     check_q("10BASE-T frame", mon.frames[0], data);
 000001     check_int("10BASE-T receiver errors", mon.errors.size(), 0);
~000001     if (mon.nfr == 1 && mon.frames[0] == data && mon.errors.size() == 0) cov.sample("eth10_frame");
~000001     if (mon.idle_ns.size() == 1 && mon.idle_ns[0] >= 250 && mon.idle_ns[0] <= 450) cov.sample("eth10_tp_idl");
 000001     mon.stopped = 1;
 000001     h.stop(1);
          endtask
        endclass
        
        class test_eth10_link_pulses extends sys_base;
~000002   `uvm_component_utils(test_eth10_link_pulses)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000002   function real period_ns(); return 25.0; endfunction
 000001   task body();
 000001     eth_mon mon = new(ETH_TDP, ETH_TDN);
 000001     int g = 99; real period = (3 + 8 * (g + 1)) * 100.0, p16 = (3 + 8 * (19999 + 1)) * 100.0e-9; bit wok = 1, pok = 1;
 000001     h.load(0, $sformatf("sys_py.load(0, 'eth10_nlp', clkdiv=3, own=%0d, set_base=%0d, set_count=2)", (1 << ETH_TDP) | (1 << ETH_TDN), ETH_TDP));
 000001     h.start(1);
 000001     fork mon.run(); join_none
 000001     h.push(0, '{g});
 000001     wait_ns(4 * period + 2000);
~000005     foreach (mon.pwidth[k]) if (mon.pwidth[k] != 100.0) wok = 0;
~000004     for (int k = 1; k < mon.pstart.size(); k++) if (mon.pstart[k] - mon.pstart[k - 1] != period) pok = 0;
 000001     check_true("link pulses seen", mon.pstart.size() >= 4, $sformatf("%0d", mon.pstart.size()));
 000001     check_true("link pulse widths are 100 ns", wok);
 000001     check_true("link pulse periods", pok);
 000001     check_int("receiver errors", mon.errors.size(), 0);
 000001     check_true("G = 19999 gives a period inside 16 +- 8 ms", p16 >= 8.0e-3 && p16 <= 24.0e-3);
~000001     if (wok && mon.pstart.size() >= 4 && mon.errors.size() == 0) cov.sample("eth10_link_pulse");
~000001     if (pok && mon.pstart.size() >= 4) cov.sample("eth10_link_interval");
 000001     mon.stopped = 1;
 000001     h.stop(1);
          endtask
        endclass
        
 000017 function automatic bit fcs_ok(iq f);
 000017   iq b; int unsigned got;
~000017   if (f.size() <= 4) return 0;
 001164   for (int i = 0; i < f.size() - 4; i++) b.push_back(f[i]);
 000017   got = f[f.size() - 4] | (f[f.size() - 3] << 8) | (f[f.size() - 2] << 16) | (f[f.size() - 1] << 24);
 000017   return got == crc32(b);
        endfunction
        
        class test_eth10_tx_buf extends sys_base;
~000002   `uvm_component_utils(test_eth10_tx_buf)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000002   function real period_ns(); return 25.0; endfunction
 000001   task body();
 000001     eth_mon mon = new(ETH_TDP, ETH_TDN);
 000001     iq frames[2]; string bnames[2] = '{"eth10_buf_min_frame", "eth10_buf_max_frame"};
 000001     h.load(0, $sformatf("sys_py.load(0, 'eth10_tx_buf', clkdiv=3, own=%0d, out_right=1, out_base=%0d, set_base=%0d, set_count=2, tx_mode=3, tx_diff=1, stuff_n=0)",
 000001                         (1 << ETH_TDP) | (1 << ETH_TDN), ETH_TDP, ETH_TDP));
 000001     h.stop(2);
 000001     h.start(1);
 000001     clks(20);
 000001     fork mon.run(); join_none
 000001     frames[0] = eth_frame("[0xFF]*6", "[2,0,0,0,0,1]", 16'h0800, "[(k * 7 + 3) & 0xFF for k in range(46)]");
 000001     frames[1] = eth_frame("[0xFF]*6", "[2,0,0,0,0,1]", 16'h88B5, "[(k * 29 + 0x5A) & 0xFF for k in range(102)]");
 000002     foreach (frames[i]) begin
 000002       iq words = '{16'h5555, 16'h5555, 16'h5555, 16'hD555}, w2 = to_words(frames[i]); int n0 = mon.nfr;
 000092       foreach (w2[k]) words.push_back(w2[k]);
 000002       h.write_imem(1 << 6, words);
 000002       h.push(0, '{words.size() - 1});
 000002       wait_ns(words.size() * 16 * 100 + 5000);
 000002       check_int({bnames[i], ": frames decoded"}, mon.nfr - n0, 1);
 000002       check_q({bnames[i], ": frame"}, mon.frames[n0], frames[i]);
 000002       check_true({bnames[i], ": frame check sequence"}, fcs_ok(mon.frames[n0]));
~000002       if (mon.nfr - n0 == 1 && mon.frames[n0] == frames[i] && fcs_ok(mon.frames[n0])) cov.sample(bnames[i]);
            end
 000001     check_int("10BASE-T receiver errors", mon.errors.size(), 0);
 000001     mon.stopped = 1;
 000001     h.stop(1);
          endtask
        endclass
        
        // Ethernet receive into the packet buffer (shared by the receive and loopback tests)
        class eth_rx_base extends sys_base;
%000000   `uvm_component_utils(eth_rx_base)
 000003   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000003   task load_rx(int eng, int div);
 000003     h.load(eng, $sformatf("sys_py.load(%0d, 'eth10_rx_buf', clkdiv=%0d, own=0, in_base=%0d, in_right=1, out_right=1, out_base=12, tx_mode=3, rx_sync=1, rx_code=1, ev_en=1, ev_pol=1, ev_pin=%0d, ev_label='sof')",
 000003                         eng, div, ETH_RDP, ETH_RDP));
          endtask
          // host side of eth10_rx_buf: word count, read the partner's memory, drop the preamble, find the frame
          // length whose check sequence is correct (an odd last byte arrives with a zero byte after it)
 000008   task rx_frame(int eng, output iq frame, output bit pre_ok);
 000008     iq n, words, raw, body;
 000008     frame.delete(); pre_ok = 0;
 000008     h.pop_wait(eng, 1, n);
~000008     if (n.size() == 0) return;
 000008     h.read_imem((eng ^ 1) << 6, n[0] ? n[0] : 64, words);
 000304     foreach (words[k]) begin raw.push_back(words[k] & 8'hFF); raw.push_back(words[k] >> 8); end
 000008     pre_ok = (raw.size() >= 8 && raw[0:7] == preamble());
~000008     if (!pre_ok) return;
 000544     for (int i = 8; i < raw.size(); i++) body.push_back(raw[i]);
 000008     frame = body;
~000002     if (fcs_ok(body)) return;
 000008     void'(body.pop_back());
 000001     if (fcs_ok(body)) frame = body;
          endtask
        endclass
        
        class test_eth10_rx_buf extends eth_rx_base;
~000002   `uvm_component_utils(test_eth10_rx_buf)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000005   task one(string bin, iq frame, real bit_ns);
 000005     iq got, tx = preamble(); bit pre;
 000377     foreach (frame[k]) tx.push_back(frame[k]);
 000005     fork eth_send(ETH_RDP, ETH_RDN, tx, bit_ns); join_none
 000005     rx_frame(0, got, pre);
 000005     wait fork;
 000005     check_true({bin, ": preamble and delimiter"}, pre);
 000005     check_q({bin, ": frame bytes"}, got, frame);
~000005     if (got == frame) cov.sample(bin);
 000005     wait_ns(5000);
          endtask
 000001   task body();
 000001     string d = "[0xFF]*6", s = "[2,0,0,0,0,2]";
 000001     bv.drive(ETH_RDP, 0); bv.drive(ETH_RDN, 0);
 000001     load_rx(0, 4);
 000001     h.stop(2);
 000001     h.start(1);
 000001     one("eth10_rx_min_frame", eth_frame(d, s, 16'h0800, "[(k * 7 + 3) & 0xFF for k in range(46)]"), 100.0);
 000001     one("eth10_rx_odd_frame", eth_frame(d, s, 16'h0800, "[(k * 13 + 1) & 0xFF for k in range(47)]"), 100.0);
 000001     one("eth10_rx_max_frame", eth_frame(d, s, 16'h88B5, "[(k * 29 + 0x5A) & 0xFF for k in range(102)]"), 100.0);
 000001     one("eth10_rx_rate_fast", eth_frame(d, s, 16'h0800, "[0xFF, 0x00] * 23"), 99.0);
 000001     one("eth10_rx_rate_slow", eth_frame(d, s, 16'h0800, "[0x0F, 0xF0] * 23"), 101.0);
 000001     h.stop(1);
          endtask
        endclass
        
        // new: a frame with a corrupted check sequence, and a runt (shorter than the 64-byte minimum)
        class test_eth10_rx_errors extends eth_rx_base;
~000002   `uvm_component_utils(test_eth10_rx_errors)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000001   task body();
 000001     iq bad, runt, got, tx; bit pre;
 000001     string d = "[0xFF]*6", s = "[2,0,0,0,0,2]";
 000001     bv.drive(ETH_RDP, 0); bv.drive(ETH_RDN, 0);
 000001     load_rx(0, 4);
 000001     h.stop(2);
 000001     h.start(1);
 000001     bad = eth_frame(d, s, 16'h0800, "[(k * 11 + 5) & 0xFF for k in range(46)]", 1);
 000064     tx = preamble(); foreach (bad[k]) tx.push_back(bad[k]);
 000001     fork eth_send(ETH_RDP, ETH_RDN, tx); join_none
 000001     rx_frame(0, got, pre);
 000001     wait fork;
 000001     check_true("bad FCS: bytes arrive", pre && got.size() >= bad.size() && got[0:bad.size() - 1] == bad);
 000001     check_true("bad FCS: check sequence reported wrong", !fcs_ok(got) && !fcs_ok(bad));
~000001     if (pre && !fcs_ok(got)) cov.sample("eth10_rx_bad_fcs");
 000001     wait_ns(5000);
 000001     runt = eth_frame(d, s, 16'h0800, "[1, 2, 3, 4, 5, 6]");
 000024     tx = preamble(); foreach (runt[k]) tx.push_back(runt[k]);
 000001     fork eth_send(ETH_RDP, ETH_RDN, tx); join_none
 000001     rx_frame(0, got, pre);
 000001     wait fork;
 000001     check_q("runt frame received intact", got, runt);
 000001     check_true("runt frame is shorter than 64 bytes", got.size() < 64);
~000001     if (got == runt && got.size() < 64) cov.sample("eth10_rx_runt");
 000001     h.stop(1);
          endtask
        endclass
        
        class test_eth10_loopback extends eth_rx_base;
~000002   `uvm_component_utils(test_eth10_loopback)
 000001   function new(string name, uvm_component parent); super.new(name, parent); endfunction
 000001   bit wire_on = 1;
 000001   task wire_pair();
 002448     while (wire_on) begin bv.drive(ETH_RDP, line(ETH_TDP)); bv.drive(ETH_RDN, line(ETH_TDN)); @(bv.lines); end
          endtask
 000001   task body();
 000001     iq frame, data = preamble(), words, got; bit pre;
 000001     fork wire_pair(); join_none
 000001     h.load(0, $sformatf("sys_py.load(0, 'eth10_tx_buf', clkdiv=4, own=%0d, out_right=1, out_base=%0d, set_base=%0d, set_count=2, tx_mode=3, tx_diff=1, stuff_n=0)",
 000001                         (1 << ETH_TDP) | (1 << ETH_TDN), ETH_TDP, ETH_TDP));
 000001     load_rx(2, 4);
 000001     h.stop(10);
 000001     h.start(5);
 000001     frame = eth_frame("[2,0,0,0,0,2]", "[2,0,0,0,0,1]", 16'h0800, "[(k * 5 + 9) & 0xFF for k in range(60)]");
 000078     foreach (frame[k]) data.push_back(frame[k]);
 000001     words = to_words(data);
 000001     h.write_imem(1 << 6, words);
 000001     h.push(0, '{words.size() - 1});
 000001     rx_frame(2, got, pre);
 000001     check_q("frame received by engine 2", got, frame);
~000001     if (got == frame) cov.sample("eth10_loopback");
 000001     wire_on = 0;
 000001     h.stop(5);
          endtask
        endclass
        
