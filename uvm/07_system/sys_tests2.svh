// Tests for the protocols beyond the core set, one per cocotb system test, and full-speed USB.
localparam int P_WR = 9, P_RD = 10, P_CS = 11, P_READY = 14, P_PCLK = 12, P_HSYNC = 13;
localparam int P_OWN = 16'h0EFF, CAN_PIN = 4, CAN_RX = 5, CAN_LOST = 7, SWD_CLK = 9, SWD_DIO = 0, OW_PIN = 1;

`define SYS_TEST(T) `uvm_component_utils(T) \
  function new(string name, uvm_component parent); super.new(name, parent); endfunction

// ---------------- 8-bit parallel bus ----------------
class par8_base extends sys_base;
  `SYS_TEST(par8_base)
  task load_par(string prog);
    h.load(0, $sformatf("sys_py.load(0, '%s', clkdiv=4, own=%0d, out_base=0, out_count=8, in_base=0, out_right=1, in_right=0, side_base=%0d, set_base=%0d, set_count=1)", prog, P_OWN, P_WR, P_CS));
    h.start(1);
    wait_ns(1000);
  endtask
  function iq with_len(iq d); iq w = d; w.push_front(d.size() - 1); return w; endfunction
endclass

class test_par8_write extends par8_base;
  `SYS_TEST(test_par8_write)
  task body();
    par8_dev dev; iq d = '{8'h00, 8'hFF, 8'hA5, 8'h5A, 8'h01, 8'h80, 8'h3C}, none;
    load_par("par8_write");
    dev = new(P_WR, P_RD, P_CS, none, 0);
    fork dev.run(); join_none
    h.push_flow(0, with_len(d));
    wait_ns(d.size() * 800 + 2000);
    check_q("bytes latched by the device", dev.written, d);
    check_int("device errors", dev.errors.size(), 0);
    check_int("CS released", line(P_CS), 1);
    if (dev.written == d && dev.errors.size() == 0) cov.sample("par8_write");
    dev.stopped = 1;
  endtask
endclass

class test_par8_read extends par8_base;
  `SYS_TEST(test_par8_read)
  task body();
    par8_dev dev; iq d = '{8'hDE, 8'hAD, 8'hBE, 8'hEF, 8'h00, 8'hFF, 8'h55}, got, n;
    load_par("par8_read");
    dev = new(P_WR, P_RD, P_CS, d, 0);
    fork dev.run(); join_none
    n.push_back(d.size() - 1); h.push(0, n);
    h.pop_wait(0, d.size(), got);
    check_q("bytes read by the chip", got, d);
    check_q("bytes taken from the device", dev.rdone, d);
    check_int("device errors (bus fight)", dev.errors.size(), 0);
    if (got == d && dev.errors.size() == 0) cov.sample("par8_read");
    dev.stopped = 1;
  endtask
endclass

class test_par8_bus extends par8_base;
  `SYS_TEST(test_par8_bus)
  task body();
    par8_dev dev; iq b[2], got, none; bit ok = 1;
    b[0] = '{8'h12, 8'h34, 8'h56, 8'h78}; b[1] = '{8'hFF, 8'h00, 8'h81};
    load_par("par8_bus");
    dev = new(P_WR, P_RD, P_CS, none, 1);
    fork dev.run(); join_none
    foreach (b[i]) begin
      h.push_flow(0, with_len(b[i]));
      h.pop_wait(0, b[i].size(), got);
      check_q("block read back", got, b[i]);
      ok &= (got == b[i]);
      dev.written.delete();
    end
    check_int("device errors (bus fight)", dev.errors.size(), 0);
    if (ok && dev.errors.size() == 0) cov.sample("par8_bus_turnaround");
    dev.stopped = 1;
  endtask
endclass

class test_par8_capture extends par8_base;
  `SYS_TEST(test_par8_capture)
  task body();
    int per[2] = '{40, 10}, len[4] = '{8, 2, 6, 8}, st; string bnames[2] = '{"par8_capture", "par8_capture_fast"};
    foreach (per[i]) begin
      par8_cam cam = new(P_PCLK, P_HSYNC, per[i] * 20.0); bit ok = 1;
      fork cam.run(); join_none
      h.load(0, $sformatf("sys_py.load(0, 'par8_capture', own=0, in_base=0, in_right=0, jmp_pin=%0d, autopush=1, push_thresh=16)", P_HSYNC));
      h.start(1);
      wait_ns(2000);
      foreach (len[k]) begin
        iq px, want, got;
        repeat (len[k]) px.push_back($urandom_range(255));
        for (int j = 0; j < len[k]; j += 2) want.push_back((px[j] << 8) | px[j + 1]);
        cam.q = px; cam.busy = 1;
        h.pop_wait(0, want.size(), got);
        check_q($sformatf("%0d clocks per pixel, %0d pixels", per[i], len[k]), got, want);
        ok &= (got == want);
        wait (!cam.busy);
      end
      wait_ns(2000);
      h.rd1(REG_STATUS, st);
      check_int("no extra words after the lines", (st >> 4) & 1, 0);
      if (ok && !((st >> 4) & 1)) cov.sample(bnames[i]);
      cam.stopped = 1; h.stop(1); wait_ns(1000);
    end
  endtask
endclass

class test_par8_ready extends par8_base;
  `SYS_TEST(test_par8_ready)
  task body();
    par8_ready_dev dev; real busy[$] = '{0.0, 12000.0, 150.0, 0.0, 9000.0, 0.0, 0.0, 15000.0};
    iq d = '{8'h11, 8'h22, 8'h33, 8'h44, 8'h55, 8'h66, 8'h77, 8'h88, 8'h99, 8'hAA};
    bv.drive(P_READY, 1);
    load_par("par8_ready");
    dev = new(P_WR, P_CS, P_READY, busy);
    fork dev.run(); join_none
    h.push_flow(0, with_len(d));
    wait_ns(60000);
    check_q("bytes latched by the device", dev.got, d);
    check_int("device errors (strobe while busy, data unstable)", dev.errors.size(), 0);
    check_true("the writer waited for READY", dev.waited > 0);
    if (dev.got == d && dev.errors.size() == 0) begin cov.sample("par8_ready_back_to_back"); if (dev.waited > 0) cov.sample("par8_ready_wait"); end
    dev.stopped = 1;
  endtask
endclass

// ---------------- CAN ----------------
class can_base extends sys_base;
  `SYS_TEST(can_base)
  function string cfg(bit arb = 0); return $sformatf("clkdiv=49, own=%0d, out_base=%0d, set_base=%0d, set_count=1, in_base=%0d, jmp_pin=%0d, out_right=0, in_right=0, tx_mode=1, stuff_n=5, stuff_any=1, poly=0x4CD1", 1 << CAN_PIN, CAN_PIN, CAN_PIN, CAN_PIN, arb ? CAN_RX : CAN_PIN); endfunction
  function iq tx_words(int id, iq d);
    iq w; int n = d.size();
    w.push_back(n / 2); w.push_back(n & 1); w.push_back(id << 4); w.push_back(n << 12);
    for (int k = 0; k + 1 < n; k += 2) w.push_back((d[k] << 8) | d[k + 1]);
    if (n & 1) w.push_back(d[n - 1] << 8);
    return w;
  endfunction
  function int rev(int v, int n); int r = 0; for (int k = 0; k < n; k++) r = (r << 1) | ((v >> k) & 1); return r; endfunction
  // the receiver delivers the first bit in bit 0, CAN sends the top bit first
  function iq unpack(iq w);
    iq f; int n = w[1];
    f.push_back((rev(w[0], 15) >> 3) & 11'h7FF); f.push_back(w[2 + (n + 1) / 2] == 0);
    for (int k = 0; k < n; k++) f.push_back(rev((n & 1) && k == n - 1 ? w[2 + k / 2] : ((k & 1) ? w[2 + k / 2] : w[2 + k / 2] >> 8), 8));
    return f;
  endfunction
endclass

class test_can_tx extends can_base;
  `SYS_TEST(test_can_tx)
  function int od_mask(); return 1 << CAN_PIN; endfunction
  task one(int id, iq d, bit ack, string bin);
    can_mon m = new(CAN_PIN, 1.0e6, ack); int irq; bit ok;
    fork m.run(); join_none
    h.wr1(REG_IRQ, 3);
    h.push_flow(0, tx_words(id, d));
    wait_ns((44 + 8 * d.size()) * 1250 + 15000);
    h.rd1(REG_IRQ, irq);
    check_q($sformatf("frame %03h at the node", id), m.last, can_want(id, d));
    check_int($sformatf("frame %03h: sender's flags", id), irq & 3, ack ? 1 : 2);
    check_int($sformatf("frame %03h: node errors", id), m.errors.size(), 0);
    if (m.last == can_want(id, d) && (irq & 3) == (ack ? 1 : 2) && m.errors.size() == 0) cov.sample(bin);
    m.stopped = 1;
  endtask
  task body();
    h.load(0, {"sys_py.load(0, 'can_tx', crc_on_out=1, ", cfg(), ")"});
    h.start(1);
    wait_ns(8000);
    one(12'h123, '{8'h11, 8'h22, 8'h33}, 1, "can_tx_ack");
    one(12'h000, '{8'h00, 8'h00, 8'hFF, 8'hFF, 8'h0F}, 1, "can_tx_stuffing");
    one(12'h7FF, '{8'hAA, 8'h55, 8'h80, 8'h01, 8'hFE, 8'h7F, 8'h00, 8'hFF}, 1, "can_tx_stuffing");
    one(12'h555, '{8'h42}, 1, "can_tx_ack");
    one(12'h321, '{8'h99}, 0, "can_tx_noack");
  endtask
endclass

class test_can_rx extends can_base;
  `SYS_TEST(test_can_rx)
  function int od_mask(); return 1 << CAN_PIN; endfunction
  task one(int id, iq d, bit bad, string bin);
    iq w, f, want = can_want(id, d); bit acked, ack_ok;
    fork can_send(CAN_PIN, id, d, 1000.0, bad, acked, ack_ok); join_none
    h.pop_wait(0, 3 + (d.size() + 1) / 2, w);
    wait fork;
    if (w.size() < 3 + (d.size() + 1) / 2) begin check_true("words from the receiver", 0, hexq(w)); return; end
    f = unpack(w);
    want[1] = !bad;
    check_q($sformatf("frame %03h received (id, CRC ok, data)", id), f, want);
    if (!bad) begin
      check_true($sformatf("frame %03h acknowledged", id), acked);
      check_true($sformatf("frame %03h: ACK right at every sample point", id), ack_ok);
      if (ack_ok) cov.sample("can_rx_ack_full_slot");
    end
    if (f == want && (bad || acked)) cov.sample(bin);
  endtask
  task body();
    h.load(0, $sformatf("sys_py.load(0, 'can_rx', rx_sync=1, rx_code=1, crc_on_in=1, ev_en=1, ev_pol=0, ev_pin=%0d, ev_label='sof', out_phase=1, %s)", CAN_PIN, cfg()));
    h.start(1);
    wait_ns(3000);
    one(12'h123, '{8'h11, 8'h22, 8'h33}, 0, "can_rx");
    one(12'h000, '{8'h00, 8'h00, 8'hFF, 8'hFF, 8'h0F}, 0, "can_rx_stuffing");
    one(12'h7FF, '{8'hAA, 8'h55, 8'h80, 8'h01, 8'hFE, 8'h7F, 8'h00, 8'hFF}, 0, "can_rx_stuffing");
    one(12'h2A5, '{}, 0, "can_rx");
    one(12'h111, '{8'h5A, 8'hC3}, 1, "can_rx_bad_crc");
  endtask
endclass

class test_can_arb extends can_base;
  `SYS_TEST(test_can_arb)
  task one(int mine, int other, iq d, bit win);
    can_arb_node nd = new(CAN_PIN, CAN_RX, other, d, 1.0e6); iq none, w; int irq, loss = -1; bit ok = 1;
    string s = $sformatf("%03h against %03h", mine, other);
    h.wr1(REG_IRQ, 7);
    fork nd.link(); nd.run(); join_none
    w.push_back(16'hFFFF); h.push(1, w);
    h.push_flow(0, tx_words(mine, none));
    wait_ns((48 + 8 * d.size()) * 1250 + 15000);
    h.rd1(REG_IRQ, irq); irq &= 7;
    check_true({s, ": node finished"}, nd.done);
    check_int({s, ": node errors"}, nd.errors.size(), 0);
    if (!win) begin
      foreach (nd.schip[k]) begin
        if (loss < 0) begin
          if (nd.schip[k] && !nd.snode[k]) loss = k;
          else if (nd.schip[k] != nd.snode[k]) ok = 0;
        end else if (!nd.schip[k]) ok = 0;
      end
      check_true({s, ": chip sent the same bits until it lost, then stayed recessive"}, ok && loss > 0);
      check_q({s, ": winner's frame intact"}, nd.frame, can_want(other, d));
      check_int({s, ": flags (2 = lost)"}, irq, 4);
      if (ok && loss > 0 && nd.frame == can_want(other, d) && irq == 4) cov.sample("can_arb_lost");
      h.wr1(REG_CMD, 8'h11);                                // as firmware does after a loss: drop the frame, restart
    end else begin
      check_true({s, ": node backed off"}, nd.lost_at >= 0);
      check_q({s, ": chip's frame received"}, nd.frame, can_want(mine, none));
      check_int({s, ": flags (0 = acknowledged)"}, irq, 1);
      if (nd.lost_at >= 0 && nd.frame == can_want(mine, none) && irq == 1) cov.sample("can_arb_won");
    end
    nd.stopped = 1; wait_ns(100);
  endtask
  task body();
    bv.drive(CAN_RX, 1);
    h.load(1, $sformatf("sys_py.load(1, 'can_arb_watch', clkdiv=4, own=%0d, in_base=%0d, in_right=0, set_base=%0d, set_count=1)", 1 << CAN_LOST, CAN_PIN, CAN_LOST));
    h.start(2);
    h.load(0, $sformatf("sys_py.load(0, 'can_arb', crc_on_out=1, ev_en=1, ev_pol=0, ev_pin=%0d, ev_label='lost', %s)", CAN_LOST, cfg(1)));
    wait_ns(2000);
    h.start(1);
    wait_ns(8000);
    one(12'h123, 12'h120, '{8'h5A}, 0);
    one(12'h7F0, 12'h0F0, '{8'h00, 8'hFF}, 0);
    one(12'h100, 12'h101, '{8'h33}, 1);
  endtask
endclass

// ---------------- NRZ, SWD, 1-Wire ----------------
class test_nrz_loop extends sys_base;
  `SYS_TEST(test_nrz_loop)
  task body();
    iq d = '{16'h0000, 16'hFFFF, 16'h8001, 16'h5555, 16'hAAAA, 16'h1234, 16'hFF00, 16'h00FF}; int divs[2] = '{4, 9};
    foreach (divs[i]) begin
      iq todo, got, one; int st, idle = 0;
      h.load(0, $sformatf("sys_py.load(0, 'nrz_tx', clkdiv=%0d, own=1, out_base=0, set_base=0, set_count=1, out_right=0, tx_mode=1)", divs[i]));
      h.load(1, $sformatf("sys_py.load(1, 'nrz_rx', clkdiv=%0d, own=0, in_base=0, out_base=12, in_right=0, tx_mode=1, rx_sync=1, rx_code=1, ev_en=1, ev_pol=0, ev_pin=0, ev_label='sof')", divs[i]));
      h.start(3);
      wait_ns(1000);
      foreach (d[k]) begin todo.push_back(d[k] >> 1); todo.push_back((d[k] & 1) << 15); end   // start bit and 15 bits, last bit
      while (got.size() < d.size() && idle < 2000) begin
        h.rd1(REG_STATUS, st); idle++;
        if (todo.size() && !(st & 1)) begin one = '{}; one.push_back(todo.pop_front()); h.push(0, one); idle = 0; end
        if ((st >> 5) & 1) begin h.pop(1, 1, one); got.push_back(one[0]); idle = 0; end
      end
      check_q($sformatf("%0d clocks per bit", divs[i] + 1), got, d);
      if (got == d) cov.sample($sformatf("nrz_%0dclk", divs[i] + 1));
      h.stop(3);
    end
  endtask
endclass

class test_swd extends sys_base;
  `SYS_TEST(test_swd)
  // one DP transfer; ack is 1 for OK
  task xfer(bit rnw, int addr, int unsigned wd, output int ack, output int unsigned rd, output bit par_ok);
    iq w, r; bit a2 = (addr >> 2) & 1, a3 = (addr >> 3) & 1;
    w.push_back((rnw ? 32'h181 : 32'h81) | (rnw << 2) | (a2 << 3) | (a3 << 4) | ((rnw ^ a2 ^ a3) << 5));
    if (!rnw) begin w.push_back(wd & 16'hFFFF); w.push_back(wd >> 16); w.push_back(^wd); end
    h.push_flow(0, w);
    h.pop_wait(0, 1, r); ack = r.size() ? r[0] : -1;
    rd = 0; par_ok = 1;
    if (rnw) begin h.pop_wait(0, 3, r); rd = r.size() == 3 ? (r[1] << 16) | r[0] : 0; par_ok = r.size() == 3 && (r[2] & 1) == ^rd; end
  endtask
  task body();
    swd_target t = new(SWD_CLK, SWD_DIO); int ack; int unsigned v; bit p, ok = 1;
    int unsigned vals[4] = '{32'hCAFEF00D, 32'h00000001, 32'h80000000, 32'hFFFFFFFF};
    fork t.run(); join_none
    h.load(0, $sformatf("sys_py.load(0, 'swd', clkdiv=4, own=%0d, out_base=%0d, set_base=%0d, set_count=1, in_base=%0d, side_base=%0d, out_right=1, in_right=1, autopull=1, pull_thresh=16, autopush=1, push_thresh=16)",
                        (1 << SWD_DIO) | (1 << SWD_CLK), SWD_DIO, SWD_DIO, SWD_DIO, SWD_CLK));
    h.start(1);
    wait_ns(2000);
    xfer(1, 0, 0, ack, v, p);
    check_int("DPIDR: ACK", ack, 1); check_int("DPIDR", v, 32'h2BA01477); check_true("DPIDR: parity", p);
    if (ack == 1 && v == 32'h2BA01477 && p) cov.sample("swd_read");
    foreach (vals[k]) begin
      xfer(0, 8, vals[k], ack, v, p); check_int("write: ACK", ack, 1); ok &= (ack == 1);
      xfer(1, 8, 0, ack, v, p); check_int("read back", v, vals[k]); check_true("read back: ACK and parity", ack == 1 && p);
      ok &= (ack == 1 && p && v == vals[k]);
    end
    check_int("target errors", t.errors.size(), 0);
    if (ok && t.errors.size() == 0) cov.sample("swd_write_read");
    t.stopped = 1;
  endtask
endclass

class test_onewire extends sys_base;
  `SYS_TEST(test_onewire)
  function int od_mask(); return 1 << OW_PIN; endfunction
  task reset(output int p); iq r; h.push_flow(0, '{1}); h.pop_wait(0, 1, r, 5000000); p = r.size() ? r[0] & 1 : -1; endtask
  task write(iq d); iq w; foreach (d[k]) w.push_back(d[k] << 2); h.push_flow(0, w); endtask
  task body();
    ow_dev dev = new(OW_PIN); iq pad, r, p8; int p; string e = "";
    fork dev.run(); join_none
    h.load(0, $sformatf("sys_py.load(0, 'onewire', clkdiv=49, own=%0d, set_base=%0d, set_count=1, in_base=%0d, in_right=1, out_right=1)", 1 << OW_PIN, OW_PIN, OW_PIN));
    h.start(1);
    wait_ns(5000);
    reset(p); check_int("presence (0 = present)", p, 0);
    if (p == 0) cov.sample("onewire_presence");
    write('{8'hCC, 8'h4E, 8'h12, 8'h34, 8'h56});
    reset(p); check_int("second presence", p, 0);
    write('{8'hCC, 8'hBE});
    repeat (9) begin h.push_flow(0, '{2}); h.pop_wait(0, 1, r, 5000000); pad.push_back(r.size() ? r[0] & 8'hFF : -1); end
    check_q("bytes stored by the device", dev.got, '{8'h12, 8'h34, 8'h56});
    check_q("scratchpad read back", pad, dev.pad());
    for (int k = 0; k < 8; k++) p8.push_back(pad[k]);
    check_int("scratchpad CRC-8", crc8_maxim(p8), pad[8]);
    foreach (dev.errors[k]) e = {e, dev.errors[k], "; "};
    check_true("device errors (slot timing, protocol)", dev.errors.size() == 0, e);
    if (pad == dev.pad() && eq(dev.got, '{8'h12, 8'h34, 8'h56}) && dev.errors.size() == 0) cov.sample("onewire_write_read");
    dev.present = 0;
    wait_ns(1000000);
    reset(p); check_int("no device: no presence", p, 1);
    if (p == 1) cov.sample("onewire_no_device");
    dev.stopped = 1;
  endtask
endclass

// ---------------- JTAG data register, PS/2 host ----------------
class test_jtag_user_dr extends sys_base;
  `SYS_TEST(test_jtag_user_dr)
  task body();
    jtag_tap tap = new(TCK, TMS, TDI, TDO, 32'h1BA00477); iq w, got, reads; int vals[3] = '{16'hA5C3, 16'h1234, 16'h0000};
    int div = py_eval_int($sformatf("sys_py.div_only(%0d, 4 * 1000000)", int'(f_clk_hz)));
    fork tap.run(); join_none
    h.load(0, $sformatf("sys_py.load(0, 'jtag', clkdiv=%0d, own=%0d, out_base=%0d, side_base=%0d, in_base=%0d, autopull=1, out_right=1, pull_thresh=0, autopush=1, in_right=1, push_thresh=8)",
                        div, (1 << TDI) | (1 << TMS) | (1 << TCK), TDI, TCK, TDO));
    h.start(1);
    w = ints(py_eval_str("sys_py.jtag_user_select_words()"));
    h.push_flow(0, w); h.pop_wait(0, w.size(), got);
    foreach (vals[k]) begin
      w = ints(py_eval_str($sformatf("sys_py.jtag_user_words(%0d)", vals[k])));
      h.push_flow(0, w); h.pop_wait(0, w.size(), got);
      reads.push_back(py_eval_int({"sys_py.jtag_user_decode('", join_ints(got), "')"}));
    end
    check_q("each scan reads the value written by the scan before", reads, '{16'h0000, 16'hA5C3, 16'h1234});
    check_int("TAP user register after the last scan", tap.user, 0);
    if (eq(reads, '{16'h0000, 16'hA5C3, 16'h1234})) cov.sample("jtag_user_dr");
    tap.stopped = 1;
  endtask
endclass

class test_ps2_host extends sys_base;
  `SYS_TEST(test_ps2_host)
  localparam int D = 6, C = 7;
  function int od_mask(); return (1 << D) | (1 << C); endfunction
  function int dec(int f); return ((f & 1) == 0 && ((f >> 10) & 1) && ($countones(f & 10'h3FE) & 1)) ? (f >> 1) & 8'hFF : -1; endfunction
  task get(int n, output iq v); iq r; h.pop_wait(0, n, r, 5000000); v.delete(); foreach (r[k]) v.push_back(dec(r[k])); endtask
  task command(int b, int n, output int ack, output iq r);
    iq w, a; w.push_back(b | ((~^(b & 8'hFF)) << 8));       // odd parity in bit 8
    h.push_flow(0, w); h.pop_wait(0, 1, a, 5000000); ack = a.size() ? a[0] & 1 : -1;
    get(n, r);
  endtask
  task body();
    ps2_kbd kb = new(D, C); iq keys = '{8'h1C, 8'hF0, 8'h1C}, got, r; int a, a2; string e = "";
    fork kb.run(); kb.watch(); join_none
    h.load(0, $sformatf("sys_py.load(0, 'ps2_host', clkdiv=49, own=%0d, in_base=%0d, set_base=%0d, set_count=2, out_base=%0d, jmp_pin=%0d, in_right=1, out_right=1)", (1 << D) | (1 << C), D, D, D, C));
    h.start(1);
    wait_ns(5000);
    kb.queue = keys;
    get(3, got);
    check_q("scancodes from the keyboard", got, keys);
    if (got == keys) cov.sample("ps2_host_rx");
    command(8'hFF, 2, a, r);
    check_int("reset: ACK bit", a, 0); check_q("reset: replies", r, '{8'hFA, 8'hAA});
    if (a == 0 && eq(r, '{8'hFA, 8'hAA})) cov.sample("ps2_host_reset");
    command(8'hED, 1, a, r); check_q("set LEDs: reply", r, '{8'hFA});
    command(8'h07, 1, a2, r); check_q("LED byte: reply", r, '{8'hFA});
    check_int("set LEDs: ACK bits", a | a2, 0);
    check_int("keyboard LEDs", kb.leds, 7);
    check_q("bytes the keyboard received", kb.cmds, '{8'hFF, 8'hED, 8'h07});
    foreach (kb.errors[k]) e = {e, kb.errors[k], "; "};
    check_true("keyboard errors (inhibit time, parity, stop)", kb.errors.size() == 0, e);
    if (kb.leds == 7 && kb.errors.size() == 0) cov.sample("ps2_host_leds");
    kb.stopped = 1;
  endtask
endclass

// ---------------- full-speed USB (12 Mbit/s) at 60 MHz ----------------
// The same agents as low speed with D+ and D- exchanged, which is how the two speeds differ on the wire:
// pin USB_DP carries D- and pin USB_DM carries D+.
class usb_fs_base extends sys_base;
  `SYS_TEST(usb_fs_base)
  function real period_ns(); return 16.666; endfunction
  function iq long_data(); iq d; for (int k = 0; k < 48; k++) d.push_back((37 * k + 11) & 8'hFF); repeat (16) d.push_back(8'hFF); return d; endfunction
endclass

class test_usb_fs_tx extends usb_fs_base;
  `SYS_TEST(test_usb_fs_tx)
  task one(usb_mon mon, int pid, iq d, string bin);
    iq w, e, p = d, n; int k0 = mon.npk;
    if (d.size() & 1) p.push_back(0);
    w.push_back((pid << 8) | 8'h80);
    for (int k = 0; k < p.size(); k += 2) w.push_back(p[k] | (p[k + 1] << 8));
    w.push_front(w.size() - 1); w.push_back(d.size() - 1);
    h.push_flow(0, w);
    wait_ns((8 * (d.size() + 4) * 7 / 6 + 6) * 1000.0 / 12 + 3000);
    e = d; e.push_front(pid);
    check_int({bin, ": one packet"}, mon.npk, k0 + 1);
    check_q({bin, ": PID and data"}, mon.packets[k0], e);
    if (mon.packets[k0] == e && mon.errors.size() == 0) cov.sample(bin);
  endtask
  task body();
    usb_mon mon; string e = "";
    h.load(0, $sformatf("sys_py.load(0, 'usb_fs_tx', clkdiv=4, own=%0d, out_right=1, out_base=%0d, set_base=%0d, set_count=2, tx_mode=2, tx_diff=1, stuff_n=6, stuff_any=0, crc_on_out=1, poly=0xA001)",
                        (1 << USB_DP) | (1 << USB_DM), USB_DP, USB_DP));
    h.start(1);
    wait_ns(2000);
    mon = new(USB_DP, USB_DM, 12.0e6);
    fork mon.run(); join_none
    one(mon, 8'hC3, '{8'h5A}, "usb_fs_tx_short");
    one(mon, 8'h4B, '{8'hFF, 8'hFF, 8'h7E, 8'h3F, 8'h00, 8'hFF}, "usb_fs_tx_stuffing");
    one(mon, 8'hC3, long_data(), "usb_fs_tx_64_bytes");
    foreach (mon.errors[k]) e = {e, mon.errors[k], "; "};
    check_true("USB receiver errors", mon.errors.size() == 0, e);
    mon.stopped = 1;
  endtask
endclass

class test_usb_fs_rx extends usb_fs_base;
  `SYS_TEST(test_usb_fs_rx)
  task one(string bin, int pid, iq d, real rate, bit bad);
    iq hd, w, by, want = d; int crc, irq; bit good;
    fork usb_send(USB_DP, USB_DM, pid, d, rate, bad); join_none
    h.pop_wait(0, 3, hd, 100000);
    if (hd.size() == 3) h.pop_wait(0, hd[2], w, 100000);
    wait fork;
    if (hd.size() < 3 || w.size() == 0) begin check_true({bin, ": words from the receiver"}, 0); return; end
    foreach (w[k]) begin by.push_back(w[k] & 8'hFF); by.push_back(w[k] >> 8); end
    if (hd[0]) void'(by.pop_back());
    if ((pid & 3) == 3) begin crc = usb_crc16(d) ^ bad; want.push_back(crc & 8'hFF); want.push_back(crc >> 8); end
    good = hd[1] == (want.size() ? 16'hB001 : 16'hFFFF);
    want.push_front(pid); want.push_front(8'h80);
    check_q({bin, ": SYNC, PID and bytes"}, by, want);
    check_int({bin, ": CRC16 register shows a good packet"}, good, !bad);
    clks(200);
    h.rd1(REG_IRQ, irq); check_int({bin, ": packet flag"}, irq & 1, 1);
    h.wr1(REG_IRQ, 1);
    if (by == want && good != bad && (irq & 1)) cov.sample(bin);
  endtask
  task body();
    bv.drive(USB_DP, 0); bv.drive(USB_DM, 1);
    h.load(0, $sformatf("sys_py.load(0, 'usb_fs_rx', clkdiv=4, own=0, in_base=%0d, in_right=1, out_base=12, tx_mode=2, stuff_n=6, stuff_any=0, rx_sync=1, rx_code=1, crc_on_in=1, poly=0xA001, ev_en=1, ev_pol=1, ev_pin=%0d, ev_label='sop')", USB_DP, USB_DP));
    h.start(1);
    wait_ns(2000);
    one("usb_fs_rx_even", 8'hC3, '{1, 2, 3, 4, 5, 6, 7, 8}, 12.0e6, 0);
    one("usb_fs_rx_odd_stuffing", 8'h4B, '{8'hFF, 8'hFF, 8'h7E, 8'h3F, 8'h00}, 12.0e6, 0);
    one("usb_fs_rx_handshake", 8'hD2, '{}, 12.0e6, 0);
    one("usb_fs_rx_bad_crc", 8'hC3, '{8'hA5, 8'h5A}, 12.0e6, 1);
    one("usb_fs_rx_64_bytes", 8'h4B, long_data(), 12.0e6, 0);
    one("usb_fs_rx_rate_fast", 8'hC3, long_data(), 12.0e6 * 1.0025, 0);
    one("usb_fs_rx_rate_slow", 8'h4B, long_data(), 12.0e6 * 0.9975, 0);
  endtask
endclass

// ---------------- four protocols at once ----------------
// UART TX 115200 (engine 0), I2C 100 kHz with an EEPROM (1), SPI mode 0 at 250 kHz (2), WS2812 (3). The host
// interleaves the traffic over its one SPI port. A sampler counts the 20 us windows in which all four moved.
class test_concurrent_protocols extends sys_base;
  `SYS_TEST(test_concurrent_protocols)
  bit busy = 1; int all4, windows;
  function int od_mask(); return (1 << SDA) | (1 << SCL); endfunction
  function int c(string kind, int arg = 0); return py_eval_int($sformatf("sys_py.i2c('%s', %0d)", kind, arg)); endfunction
  task sampler();
    logic [15:0] grp[4]; grp[0] = 1 << TX; grp[1] = (1 << SDA) | (1 << SCL); grp[2] = (1 << SCK) | (1 << MOSI) | (1 << CS); grp[3] = 1 << LED;
    while (busy) begin
      logic [15:0] last = bv.lines, moved = 0; int n = 0;
      repeat (200) begin wait_ns(100); moved |= bv.lines ^ last; last = bv.lines; end
      foreach (grp[k]) n += |(moved & grp[k]);
      windows++; if (n == 4) all4++;
    end
  endtask
  task body();
    uart_mon um = new(TX, 115200); i2c_eeprom ee = new(SDA, SCL, 8'h50, 0.0); ws2812_mon lm = new(LED);
    iq resp = '{8'h3C, 8'hA5, 8'h96}, sent, acks, w, got, mem; spi_periph sp = new(SCK, MOSI, MISO, CS, 0, resp); bit ok = 1;
    fork um.run(); ee.run(); lm.run(); sp.run(); join_none
    load_uart_tx(0, 115200);
    h.load(1, $sformatf("sys_py.load(1, 'i2c_controller', origin=0, clkdiv=sys_py.div_only(%0d, 800000), own=%0d, out_base=%0d, set_base=%0d, set_count=1, in_base=%0d, side_base=%0d, side_dir=1, out_right=0, in_right=0)",
                        int'(f_clk_hz), (1 << SDA) | (1 << SCL), SDA, SDA, SDA, SCL));
    h.load(2, $sformatf("sys_py.load(2, 'spi_controller_mode0', origin=16, clkdiv=sys_py.div_only(%0d, 1000000), own=%0d, side_base=%0d, out_base=%0d, in_base=%0d, set_base=%0d, set_count=1, out_right=0, pull_thresh=8, in_right=0)",
                        int'(f_clk_hz), (1 << SCK) | (1 << MOSI) | (1 << CS), SCK, MOSI, MISO, CS));
    h.load(3, $sformatf("sys_py.load(3, 'ws2812', clkdiv=sys_py.div_only(%0d, 1.0 / 120e-9), own=%0d, side_base=%0d, autopull=1, out_right=0, pull_thresh=8)", int'(f_clk_hz), 1 << LED, LED));
    fork sampler(); join_none
    h.start(15);
    for (int r = 0; r < 4; r++) begin
      iq b, f, s;
      h.push_flow(1, q3(c("start"), c("write", 8'h50 << 1), c("write", 8'h20 + r)));
      w = '{}; w.push_back(c("write", 8'hA0 + r)); w.push_back(c("stop")); h.push_flow(1, w);
      b = q3(8'h30 + r, 8'hC0 | r, 8'h0F); b.push_back(8'hF0 ^ r);
      h.push_flow(0, b); foreach (b[k]) sent.push_back(b[k]);
      s = q3(8'h9F, r, 8'h5A); w = s; w.push_front(2); h.push_flow(2, w);
      f = q3(8'h10 * r, 8'hFF - r, 8'h55 + r); h.push_flow(3, f);
      h.pop_wait(1, 3, got); foreach (got[k]) acks.push_back(got[k]);
      h.pop_wait(2, 3, got); check_q("SPI bytes at the host", got, resp); ok &= (got == resp);
      check_q("SPI bytes at the device", sp.last_frame, s);
      wait_ns(60000);                                       // longer than 50 us: the LEDs latch
      check_q("LED frame", lm.frames[r], f); ok &= (lm.frames[r] == f);
    end
    h.push_flow(1, q3(c("start"), c("write", 8'h50 << 1), c("write", 8'h20))); w = '{}; w.push_back(c("rstart")); h.push_flow(1, w);
    h.push_flow(1, q3(c("write", 8'hA1), c("read", 1), c("read", 1)));
    h.push_flow(1, q3(c("read", 1), c("read", 0), c("stop")));
    h.pop_wait(1, 7, got);
    wait_ns(20000); busy = 0;
    check_q("UART bytes", um.bytes, sent); check_int("UART errors", um.errors.size(), 0);
    check_q("I2C write ACKs", acks, '{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0});
    for (int k = 0; k < 4; k++) mem.push_back(ee.mem[8'h20 + k]);
    check_q("EEPROM contents", mem, '{8'hA0, 8'hA1, 8'hA2, 8'hA3});
    check_q("I2C read back", got, '{0, 0, 0, 8'hA0, 8'hA1, 8'hA2, 8'hA3});
    check_int("SPI and LED errors", sp.errors.size() + lm.errors.size(), 0);
    check_true("at least 3 windows of 20 us with all four protocols active", all4 >= 3, $sformatf("%0d of %0d", all4, windows));
    if (ok && um.bytes == sent && eq(mem, '{8'hA0, 8'hA1, 8'hA2, 8'hA3}) && all4 >= 3) cov.sample("concurrent_four_protocols");
    um.stopped = 1; ee.stop(); lm.stopped = 1; sp.stop();
  endtask
endclass
