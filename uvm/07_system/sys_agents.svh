// Protocol agents (device models) for the system bench, each written from its standard.
// An agent runs as a forked thread; stop() makes it leave its loop at the next pin change.

// ---------------- UART (8N1) ----------------
class uart_mon;
  int p; real bit_ns; iq bytes; sq errors; bit stopped;
  function new(int pin, real baud); p = pin; bit_ns = 1.0e9 / baud; endfunction
  task automatic run();
    wait_level(p, 1, stopped);
    forever begin
      int v = 0;
      wait_level(p, 0, stopped); if (stopped) return;          // start-bit edge
      wait_ns($floor(bit_ns / 2));
      if (line(p) != 0) begin errors.push_back("glitch: start bit not low in its middle"); continue; end
      for (int k = 0; k < 8; k++) begin wait_ns($floor(bit_ns)); v |= line(p) << k; end
      wait_ns($floor(bit_ns));
      if (line(p) != 1) errors.push_back($sformatf("framing: stop bit low after byte %02h", v));
      bytes.push_back(v);
      wait_level(p, 1, stopped); if (stopped) return;
    end
  endtask
endclass

task automatic uart_send(int p, iq data, real baud, int gap_bits = 1, bit stop_level = 1, int break_bits = 0);
  real bit_ns = $floor(1.0e9 / baud);
  bv.drive(p, 1); wait_ns(2 * bit_ns);
  if (break_bits > 0) begin bv.drive(p, 0); wait_ns(break_bits * bit_ns); bv.drive(p, 1); wait_ns(2 * bit_ns); end
  foreach (data[i]) begin
    bv.drive(p, 0); wait_ns(bit_ns);
    for (int k = 0; k < 8; k++) begin bv.drive(p, (data[i] >> k) & 1); wait_ns(bit_ns); end
    bv.drive(p, stop_level); wait_ns(bit_ns);
    bv.drive(p, 1); wait_ns(bit_ns * gap_bits);
  end
endtask

// ---------------- SPI peripheral, any mode ----------------
class spi_periph;
  int sck, mosi, miso, cs, cpol, cpha; iq resp; iq last_frame; int nframes; sq errors; bit stopped;
  function new(int sck_, int mosi_, int miso_, int cs_, int mode, iq r);
    sck = sck_; mosi = mosi_; miso = miso_; cs = cs_; cpol = (mode >> 1) & 1; cpha = mode & 1; resp = r;
  endfunction
  task automatic edge_wait(bit lead, output bit ok);
    bit target = lead ? !cpol : cpol;
    forever begin
      if (stopped || line(cs) == 1) begin ok = 0; return; end
      if (line(sck) == target) begin ok = 1; return; end
      @(bv.lines);
    end
  endtask
  task automatic run();
    forever begin
      iq frame; int nbyte = 0; bit ok = 1;
      wait_level(cs, 1, stopped); wait_level(cs, 0, stopped); if (stopped) return;
      if (line(sck) != cpol) errors.push_back($sformatf("SCK idle level %0d at CS fall, mode needs %0d", line(sck), cpol));
      while (line(cs) == 0 && ok) begin
        int r = resp[nbyte % resp.size()], rx = 0;
        for (int k = 7; k >= 0; k--) begin
          if (cpha == 0) begin
            bv.drive(miso, (r >> k) & 1);
            edge_wait(1, ok); if (!ok) break;
            rx = (rx << 1) | line(mosi);
            edge_wait(0, ok); if (!ok) break;
          end else begin
            edge_wait(1, ok); if (!ok) break;
            bv.drive(miso, (r >> k) & 1);
            edge_wait(0, ok); if (!ok) break;
            rx = (rx << 1) | line(mosi);
          end
        end
        if (ok) begin frame.push_back(rx); nbyte++; end
      end
      if (stopped) return;
      last_frame = frame; nframes++;
    end
  endtask
  function void stop(); stopped = 1; bv.release_pin(miso); endfunction
endclass

// ---------------- SPI controller (mode 0) driving the chip as a target ----------------
class spi_ctl;
  int sck, mosi, miso, cs; real half;
  function new(int sck_, int mosi_, int miso_, int cs_, real half_ns);
    sck = sck_; mosi = mosi_; miso = miso_; cs = cs_; half = half_ns;
    bv.drive(cs, 1); bv.drive(sck, 0); bv.drive(mosi, 0);
  endfunction
  task automatic frame(iq data, output iq got, input int bits = -1);
    int n = 0;
    got.delete();
    bv.drive(cs, 0); wait_ns(2 * half);
    foreach (data[i]) begin
      int rx = 0;
      for (int k = 7; k >= 0; k--) begin
        if (bits >= 0 && n == bits) break;
        bv.drive(mosi, (data[i] >> k) & 1); wait_ns(half);
        rx = (rx << 1) | line(miso);
        bv.drive(sck, 1); wait_ns(half); bv.drive(sck, 0);
        n++;
      end
      got.push_back(rx);
      if (bits >= 0 && n == bits) break;
      if (bits < 0) wait_ns(half);
    end
    wait_ns(half); bv.drive(cs, 1); wait_ns(4 * half);
  endtask
endclass

// ---------------- I2C EEPROM target (256 bytes, optional clock stretching) ----------------
class i2c_eeprom;
  int sda, scl, addr; int mem[256]; int ptr; real stretch_ns; sq log; bit stopped;
  function new(int sda_, int scl_, int a, real stretch);
    sda = sda_; scl = scl_; addr = a; stretch_ns = stretch;
    foreach (mem[k]) mem[k] = 8'hFF;
  endfunction
  task automatic wscl(bit v); wait_level(scl, v, stopped); endtask
  task automatic run();
    forever begin
      wait_level(sda, 1, stopped); wait_level(sda, 0, stopped); if (stopped) return;
      if (line(scl) != 1) continue;
      log.push_back("S");
      wscl(0);
      transaction();
      if (stopped) return;
    end
  endtask
  // 8 bits sampled while SCL is high; ev = "S" or "P" if a START or STOP happens instead
  task automatic read_byte(output int v, output string ev);
    v = 0; ev = "";
    for (int k = 0; k < 8; k++) begin
      bit b;
      wscl(1); if (stopped) return;
      b = line(sda);
      while (line(scl) == 1) begin
        if (stopped) return;
        if (line(sda) != b) begin ev = (b == 0) ? "P" : "S"; return; end
        @(bv.lines);
      end
      v = (v << 1) | b;
    end
  endtask
  task automatic watch_stop();
    wscl(0);
    forever begin
      bit lv;
      wscl(1); if (stopped) return;
      lv = line(sda);
      while (line(scl) == 1) begin
        if (stopped) return;
        if (line(sda) != lv) begin log.push_back(lv == 0 ? "P" : "S"); return; end
        @(bv.lines);
      end
    end
  endtask
  task automatic ack(bit a, int first_bit = -1);
    wait_ns(50);
    bv.pull_low(sda, a);
    wscl(1); wscl(0);
    if (stretch_ns > 0) begin
      bv.pull_low(scl, 1);
      wait_ns(50);
      bv.pull_low(sda, first_bit < 0 ? 0 : (first_bit == 0));
      wait_ns(stretch_ns);
      bv.pull_low(scl, 0);
    end else begin
      wait_ns(50);
      bv.pull_low(sda, 0);
    end
  endtask
  task automatic send_bytes(bit first_ready);
    forever begin
      int v = mem[ptr]; bit a;
      for (int k = 7; k >= 0; k--) begin
        if (first_ready) first_ready = 0;
        else begin wscl(0); wait_ns(50); bv.pull_low(sda, ((v >> k) & 1) == 0); end
        wscl(1);
      end
      wscl(0); wait_ns(50); bv.pull_low(sda, 0);
      wscl(1);
      a = (line(sda) == 0);
      log.push_back($sformatf("r %02h=%02h %s", ptr, v, a ? "A" : "NA"));
      ptr = (ptr + 1) & 8'hFF;
      if (!a || stopped) return;
    end
  endtask
  task automatic transaction();
    bit first = 1, got_ptr = 0;
    forever begin
      int v; string ev;
      read_byte(v, ev); if (stopped) return;
      if (ev != "") begin
        log.push_back(ev);
        if (ev == "P") return;
        first = 1; wscl(0); continue;            // repeated START
      end
      if (first) begin
        first = 0;
        if ((v >> 1) != addr) begin log.push_back($sformatf("addr %02h NACK", v >> 1)); watch_stop(); return; end
        log.push_back($sformatf("addr %02h %s", v >> 1, (v & 1) ? "R" : "W"));
        if (v & 1) begin
          ack(1, (mem[ptr] >> 7) & 1);
          send_bytes(stretch_ns > 0);
          return;
        end
        ack(1); got_ptr = 0; continue;
      end
      if (!got_ptr) begin ptr = v; got_ptr = 1; log.push_back($sformatf("ptr %02h", v)); end
      else begin mem[ptr] = v; log.push_back($sformatf("w %02h=%02h", ptr, v)); ptr = (ptr + 1) & 8'hFF; end
      ack(1);
    end
  endtask
  function void stop(); stopped = 1; bv.pull_low(sda, 0); bv.pull_low(scl, 0); endfunction
endclass

// ---------------- PS/2 device (device-clocked, odd parity) ----------------
task automatic ps2_send(int data_pin, int clk_pin, int b, real period_ns = 60000.0, bit bad_parity = 0);
  int ones = $countones(b & 8'hFF);
  int parity = 1 ^ (ones & 1);
  int bits[11];
  real half = $floor(period_ns / 2), q = $floor(half / 2);
  if (bad_parity) parity ^= 1;
  bits[0] = 0; for (int k = 0; k < 8; k++) bits[k + 1] = (b >> k) & 1; bits[9] = parity; bits[10] = 1;
  foreach (bits[i]) begin
    bv.drive(data_pin, bits[i]); wait_ns(q);
    bv.drive(clk_pin, 0); wait_ns(half);
    bv.drive(clk_pin, 1); wait_ns(half - q);
  end
  bv.drive(data_pin, 1);
  wait_ns(2 * period_ns);
endtask

// ---------------- WS2812 LED data line ----------------
class ws2812_mon;
  int p; iq frames[8]; int nfr; int cur_bits[$]; sq errors; bit stopped;
  function new(int pin); p = pin; endfunction
  task automatic run();
    realtime last_rise = -1, t_rise, high;
    forever begin
      wait_level(p, 1, stopped); if (stopped) return;
      t_rise = $realtime;
      if (last_rise >= 0) begin
        realtime period = (t_rise - last_rise) / 1ns;
        if (period > 50000) begin if (frames[nfr].size() > 0 && nfr < 7) nfr++; end
        else if (!(period >= 650 && period <= 1850)) errors.push_back($sformatf("bit period %0.0f ns", period));
      end
      last_rise = t_rise;
      wait_level(p, 0, stopped); if (stopped) return;
      high = ($realtime - t_rise) / 1ns;
      if (high >= 250 && high <= 550) cur_bits.push_back(0);
      else if (high >= 650 && high <= 950) cur_bits.push_back(1);
      else errors.push_back($sformatf("high time %0.0f ns", high));
      if (cur_bits.size() == 8) begin
        int v = 0; foreach (cur_bits[k]) v = (v << 1) | cur_bits[k];
        frames[nfr].push_back(v); cur_bits.delete();
      end
    end
  endtask
endclass

// ---------------- JTAG TAP (IEEE 1149.1), 4-bit IR: IDCODE 0001, USER 1000 (16-bit read/write), BYPASS 1111 ----------------
class jtag_tap;
  typedef enum {TLR, RTI, SDS, CDR, SDR, E1D, PDR, E2D, UDR, SIS, CIR, SIR, E1I, PIR, E2I, UIR} st_e;
  int tck, tms, tdi, tdo; int unsigned idcode; st_e state = TLR; int ir = 1, ir_sh, dr_len = 32;
  longint unsigned dr; int user = 0; bit stopped;
  function new(int tck_, int tms_, int tdi_, int tdo_, int unsigned id);
    tck = tck_; tms = tms_; tdi = tdi_; tdo = tdo_; idcode = id; bv.drive(tdo, 1);
  endfunction
  function st_e nxt(st_e s, bit m);
    case (s)
      TLR: return m ? TLR : RTI;  RTI: return m ? SDS : RTI;  SDS: return m ? SIS : CDR;
      CDR: return m ? E1D : SDR;  SDR: return m ? E1D : SDR;  E1D: return m ? UDR : PDR;
      PDR: return m ? E2D : PDR;  E2D: return m ? UDR : SDR;  UDR: return m ? SDS : RTI;
      SIS: return m ? TLR : CIR;  CIR: return m ? E1I : SIR;  SIR: return m ? E1I : SIR;
      E1I: return m ? UIR : PIR;  PIR: return m ? E2I : PIR;  E2I: return m ? UIR : SIR;
      default: return m ? SDS : RTI;   // UIR
    endcase
  endfunction
  task automatic run();
    forever begin
      bit m, d;
      wait_level(tck, 0, stopped); wait_level(tck, 1, stopped); if (stopped) return;
      m = line(tms); d = line(tdi);
      if (state == SDR) dr = (dr >> 1) | (longint'(d) << (dr_len - 1));
      else if (state == SIR) ir_sh = (ir_sh >> 1) | (d << 3);
      state = nxt(state, m);
      if (state == TLR) ir = 1;
      else if (state == CDR) begin if (ir == 1) begin dr = idcode; dr_len = 32; end else if (ir == 8) begin dr = user; dr_len = 16; end else begin dr = 0; dr_len = 1; end end
      else if (state == CIR) ir_sh = 1;
      else if (state == UIR) ir = ir_sh;
      else if (state == UDR && ir == 8) user = dr;
      wait_level(tck, 0, stopped); if (stopped) return;
      if (state == SDR) bv.drive(tdo, dr & 1);
      else if (state == SIR) bv.drive(tdo, ir_sh & 1);
    end
  endtask
endclass

// ---------------- low-speed USB (USB 2.0 chapter 7) ----------------
// line states: J = D- high (idle), K = D+ high, SE0 = both low, SE1 = both high
function automatic string usb_state(int dp, int dm);
  if (line(dp) && line(dm)) return "SE1";
  if (!line(dp) && !line(dm)) return "SE0";
  return line(dp) ? "K" : "J";
endfunction

class usb_mon;
  int dp, dm; real t_bit; iq packets[16]; int npk; sq errors; bit stopped;
  function new(int dp_, int dm_, real bitrate = 1.5e6); dp = dp_; dm = dm_; t_bit = 1.0e9 / bitrate; endfunction
  task automatic run();
    forever begin
      realtime t[$]; string s[$]; realtime t_se0; real se0_bits;
      while (usb_state(dp, dm) != "K") begin if (stopped) return; @(bv.lines); end
      t.push_back($realtime / 1ns); s.push_back("K");
      forever begin
        string st;
        @(bv.lines); if (stopped) return;
        st = usb_state(dp, dm);
        if (st == s[$]) continue;
        t.push_back($realtime / 1ns); s.push_back(st);
        if (st == "SE1") errors.push_back("SE1 (D+ and D- both high)");
        if (st == "SE0") break;
      end
      t_se0 = t[$];
      while (usb_state(dp, dm) == "SE0") begin if (stopped) return; @(bv.lines); end
      se0_bits = ($realtime / 1ns - t_se0) / t_bit;
      if (!(se0_bits >= 1.5 && se0_bits <= 2.5)) errors.push_back($sformatf("end of packet SE0 lasted %0.2f bit times", se0_bits));
      if (usb_state(dp, dm) != "J") errors.push_back({"line after SE0 is ", usb_state(dp, dm), ", not J"});
      decode(t);
    end
  endtask
  function void decode(realtime t[$]);
    int raw[$], bits[$], ones = 0, k = 0, data[$], pid; int body[$];
    for (int i = 0; i + 1 < t.size(); i++) begin
      int n = $rtoi((t[i + 1] - t[i]) / t_bit + 0.5);
      if (n < 1) begin errors.push_back("pulse shorter than one bit"); return; end
      raw.push_back(0); repeat (n - 1) raw.push_back(1);
    end
    while (k < raw.size()) begin
      bits.push_back(raw[k]);
      ones = raw[k] ? ones + 1 : 0;
      if (ones == 6) begin
        k++;
        if (k < raw.size() && raw[k] != 0) errors.push_back("missing stuffed 0 after six 1s");
        ones = 0;
      end
      k++;
    end
    if (bits.size() < 8 || bits[0:7] != '{0, 0, 0, 0, 0, 0, 0, 1}) begin errors.push_back("bad SYNC"); return; end
    for (int i = 8; i < bits.size(); i++) body.push_back(bits[i]);
    for (int i = 0; i + 8 <= body.size(); i += 8) begin
      int v = 0; for (int j = 0; j < 8; j++) v |= body[i + j] << j; data.push_back(v);
    end
    if (body.size() % 8) errors.push_back($sformatf("%0d bits after the last whole byte", body.size() % 8));
    if (data.size() == 0) begin errors.push_back("no PID"); return; end
    pid = data[0];
    if ((pid >> 4) != ((~pid) & 4'hF)) errors.push_back($sformatf("PID check nibble wrong: %02h", pid));
    data.pop_front();
    if ((pid & 3) == 3) begin
      int crc; iq pl;
      if (data.size() < 2) begin errors.push_back("data packet without CRC16"); return; end
      crc = data[data.size() - 2] | (data[data.size() - 1] << 8);
      for (int i = 0; i + 2 < data.size(); i++) pl.push_back(data[i]);
      if (crc != usb_crc16(pl)) errors.push_back($sformatf("CRC16 %04h, expected %04h", crc, usb_crc16(pl)));
      data = pl;
    end
    if (npk < 16) begin packets[npk].push_back(pid); foreach (data[i]) packets[npk].push_back(data[i]); npk++; end
  endfunction
endclass

// bits of a low-speed packet on D+ (1 = K), first bit first: SYNC, PID, data, CRC16 (data PIDs), stuffing, NRZI
function automatic iq usb_levels(int pid, iq data, bit crc_error);
  iq raw, st, lv; iq body = data; int ones = 0, l = 0;
  for (int k = 0; k < 7; k++) raw.push_back(0); raw.push_back(1);
  for (int k = 0; k < 8; k++) raw.push_back((pid >> k) & 1);
  if ((pid & 3) == 3) begin
    int crc = usb_crc16(data) ^ (crc_error ? 1 : 0);
    body.push_back(crc & 8'hFF); body.push_back((crc >> 8) & 8'hFF);
  end
  foreach (body[i]) for (int k = 0; k < 8; k++) raw.push_back((body[i] >> k) & 1);
  foreach (raw[i]) begin
    st.push_back(raw[i]); ones = raw[i] ? ones + 1 : 0;
    if (ones == 6) begin st.push_back(0); ones = 0; end
  end
  foreach (st[i]) begin if (st[i] == 0) l ^= 1; lv.push_back(l); end
  return lv;
endfunction

task automatic usb_send(int dp, int dm, int pid, iq data, real bitrate = 1.5e6, bit crc_error = 0, bit no_eop = 0);
  iq lv = usb_levels(pid, data, crc_error);
  real t_bit = 1.0e9 / bitrate; realtime t0 = $realtime / 1ns; int k = 0;
  foreach (lv[i]) begin
    bv.drive(dp, lv[i]); bv.drive(dm, !lv[i]); k++;
    wait_ns(t0 + k * t_bit - $realtime / 1ns);
  end
  if (!no_eop) begin
    bv.drive(dp, 0); bv.drive(dm, 0); k += 2; wait_ns(t0 + k * t_bit - $realtime / 1ns);
  end
  bv.drive(dp, 0); bv.drive(dm, 1); k++; wait_ns(t0 + k * t_bit - $realtime / 1ns);
endtask

// ---------------- 10BASE-T (IEEE 802.3 clause 14) ----------------
// line states: "+" (TD+ high, TD- low), "-" (TD+ low, TD- high), "0" silence, "X" both high
function automatic string eth_state(int p, int n);
  if (line(p) && line(n)) return "X";
  return line(p) ? "+" : (line(n) ? "-" : "0");
endfunction

class eth_mon;
  int p, n; real T; iq frames[8]; int nfr; real pstart[$], pwidth[$], idle_ns[$]; sq errors; bit stopped;
  function new(int p_, int n_, real bit_ns = 100.0); p = p_; n = n_; T = bit_ns; endfunction
  task automatic run();
    forever begin
      realtime t[$]; string s[$];
      while (eth_state(p, n) == "0") begin if (stopped) return; @(bv.lines); end
      t.push_back($realtime / 1ns); s.push_back(eth_state(p, n));
      while (s[$] != "0") begin
        string st;
        @(bv.lines); if (stopped) return;
        st = eth_state(p, n);
        if (st == s[$]) continue;
        t.push_back($realtime / 1ns); s.push_back(st);
        if (st == "X") errors.push_back("TD+ and TD- both high");
      end
      classify(t, s);
    end
  endtask
  function void classify(realtime t[$], string s[$]);
    int bits[$], used = -1, nafter; realtime mid, t_last, idle_start, idle;
    iq body;
    if (s.size() == 2 && s[0] == "+" && s[1] == "0") begin
      real w = t[1] - t[0];
      if (!(w >= 0.8 * T && w <= 1.3 * T)) errors.push_back($sformatf("link pulse %0.0f ns wide", w));
      pstart.push_back(t[0]); pwidth.push_back(w);
      return;
    end
    mid = t[0] + T / 2;
    forever begin
      int found = -1;
      for (int k = used + 1; k < s.size() - 1; k++) begin
        if (k == 0) continue;
        if (t[k] - mid <= T / 4 && mid - t[k] <= T / 4) begin found = k; break; end
      end
      if (found < 0) break;
      used = found;
      bits.push_back(s[found] == "+");
      mid = t[found] + T;
    end
    t_last = (used >= 0) ? t[used] : t[0];
    nafter = s.size() - 2 - (used < 0 ? 0 : used);       // transitions after the last bit, excluding the final "0"
    if (nafter > 1 || (nafter == 1 && (s[used + 1] != "+" || (t[used + 1] - (t_last + T / 2) > T / 4) || ((t_last + T / 2) - t[used + 1] > T / 4)))) begin
      errors.push_back("transitions after the last bit"); return;
    end
    idle_start = (nafter == 1) ? t[used + 1] : t_last;
    if (bits.size() > 0 && bits[$] == 0 && nafter == 0) begin errors.push_back("frame ends low, no TP_IDL"); return; end
    idle = t[$] - idle_start;
    idle_ns.push_back(idle);
    if (!(idle >= 2.5 * T && idle <= 4.5 * T)) errors.push_back($sformatf("TP_IDL %0.0f ns", idle));
    if (bits.size() < 64) begin errors.push_back("bad preamble or start frame delimiter (short)"); return; end
    for (int k = 0; k < 56; k++) if (bits[k] != ((k % 2) == 0)) begin errors.push_back("bad preamble"); return; end
    if (bits[56:63] != '{1, 0, 1, 0, 1, 0, 1, 1}) begin errors.push_back("bad start frame delimiter"); return; end
    if ((bits.size() - 64) % 8) errors.push_back("bits after the last whole byte");
    for (int i = 64; i + 8 <= bits.size(); i += 8) begin int v = 0; for (int j = 0; j < 8; j++) v |= bits[i + j] << j; body.push_back(v); end
    if (nfr < 8) begin frames[nfr] = body; nfr++; end
  endfunction
endclass

task automatic eth_send(int p, int n, iq data, real bit_ns = 100.0, real idle_ns = 300.0);
  realtime t0 = $realtime / 1ns; real t = 0, half = bit_ns / 2;
  foreach (data[i]) for (int k = 0; k < 8; k++) begin
    int b = (data[i] >> k) & 1;
    bv.drive(p, !b); bv.drive(n, b);  t += half; wait_ns(t0 + t - $realtime / 1ns);
    bv.drive(p, b);  bv.drive(n, !b); t += half; wait_ns(t0 + t - $realtime / 1ns);
  end
  bv.drive(p, 1); bv.drive(n, 0); t += idle_ns; wait_ns(t0 + t - $realtime / 1ns);
  bv.drive(p, 0); bv.drive(n, 0);
endtask
