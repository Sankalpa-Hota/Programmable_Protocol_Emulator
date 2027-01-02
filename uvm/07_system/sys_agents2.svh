// Protocol agents, second part: parallel bus, CAN, SWD, 1-Wire and a PS/2 keyboard that also takes commands.
// Each is written from its standard. stop() ends the thread at the next step.

function automatic int data8(); return bv.lines[7:0]; endfunction
function automatic real now_ns(); return $realtime / 1ns; endfunction
task automatic until_ns(real t); if (t > now_ns()) wait_ns(t - now_ns()); endtask
function automatic void put8(int v); for (int p = 0; p < 8; p++) bv.drive(p, (v >> p) & 1); endfunction
function automatic void free8(); for (int p = 0; p < 8; p++) bv.release_pin(p); endfunction

// ---------------- 8-bit parallel device: WR and RD strobes, chip select, all active low ----------------
class par8_dev;
  int wr, rd, cs; iq resp, written, rdone; bit readback, stopped; sq errors;
  function new(int wr_, int rd_, int cs_, iq r, bit rb); wr = wr_; rd = rd_; cs = cs_; resp = r; readback = rb; endfunction
  task automatic run();
    bit w0 = line(wr), r0 = line(rd), driving = 0; int lat = -1, t_low = 0, nrd = 0;
    while (!stopped) begin
      bit w, r;
      wait_ns(10);
      w = line(wr); r = line(rd);
      if (w != w0) begin
        if (line(cs)) errors.push_back("WR strobe with CS high");
        if (!w) begin lat = data8(); nrd = 0; end
        else begin if (lat >= 0) written.push_back(lat); lat = -1; end
        w0 = w;
      end else if (!w && lat >= 0 && data8() != lat) begin errors.push_back("data changed while WR low"); lat = data8(); end
      if (r != r0) begin
        if (line(cs)) errors.push_back("RD strobe with CS high");
        if (!r) t_low = 0;
        else begin if (driving) rdone.push_back(data8()); free8(); driving = 0; nrd++; end
        r0 = r;
      end else if (!r && !line(cs)) begin
        t_low += 10;
        if (!driving && t_low >= 40) begin
          iq s = readback ? written : resp;
          put8(s.size() ? s[nrd % s.size()] : 8'hFF); driving = 1;
        end
      end
      if (driving && bv.uio_oe != 0) begin errors.push_back("bus fight"); driving = 0; end
    end
    free8();
  endtask
endclass

// camera: free-running pixel clock; data and line-valid change on its falling edge
class par8_cam;
  int pclk, hsync; real half; iq q; bit stopped, busy;
  function new(int c, int h, real period); pclk = c; hsync = h; half = period / 2; bv.drive(c, 0); bv.drive(h, 0); put8(0); endfunction
  task automatic cycle(); wait_ns(half); bv.drive(pclk, 1); wait_ns(half); bv.drive(pclk, 0); endtask
  task automatic run();
    while (!stopped) begin
      if (!busy) begin cycle(); continue; end
      foreach (q[k]) begin bv.drive(hsync, 1); put8(q[k]); cycle(); end
      bv.drive(hsync, 0); put8(8'hA5); busy = 0;            // junk on the bus between lines
    end
  endtask
endclass

// write-only device with READY: busy for a chosen time after every byte
class par8_ready_dev;
  int wr, cs, ready, waited; real busy[$], t_ready = -1; iq got; sq errors; bit stopped;
  function new(int w, int c, int r, real b[$]); wr = w; cs = c; ready = r; busy = b; bv.drive(r, 1); endfunction
  task automatic run();
    forever begin
      int v; real t;
      wait_level(wr, 1, stopped); wait_level(wr, 0, stopped); if (stopped) return;
      if (line(cs)) continue;
      if (!line(ready)) errors.push_back("WR fell while READY was low");
      if (t_ready >= 0 && now_ns() - t_ready < 300) waited++;
      #1ps; v = data8();
      while (!line(wr)) begin
        if (data8() != v) begin errors.push_back("data changed while WR was low"); break; end
        wait_ns(10);
      end
      got.push_back(v);
      t = busy[(got.size() - 1) % busy.size()];
      if (t > 0) begin bv.drive(ready, 0); wait_ns(t); bv.drive(ready, 1); t_ready = now_ns(); end
    end
  endtask
endclass

// ---------------- CAN 2.0A data frames ----------------
// CRC-15: x^15+x^14+x^10+x^8+x^7+x^4+x^3+1, start 0, MSB first
function automatic int can_crc15(iq bits);
  int c = 0;
  foreach (bits[k]) begin bit top = (c >> 14) & 1; c = (c << 1) & 16'h7FFF; if (top ^ bits[k][0]) c ^= 16'h4599; end
  return c;
endfunction
function automatic void put_msb(ref iq b, input int v, input int n); for (int k = n - 1; k >= 0; k--) b.push_back((v >> k) & 1); endfunction
function automatic int get_msb(iq b, int a, int n); int v = 0; for (int k = 0; k < n; k++) v = (v << 1) | b[a + k]; return v; endfunction
function automatic iq can_bits(int id, iq data);           // start of frame to the end of the CRC, no stuffing
  iq b; b.push_back(0); put_msb(b, id, 11); put_msb(b, 0, 3); put_msb(b, data.size(), 4);
  foreach (data[k]) put_msb(b, data[k], 8);
  put_msb(b, can_crc15(b), 15);
  return b;
endfunction
function automatic iq can_stuff(iq b);
  iq o; int run = 0, last = -1;
  foreach (b[k]) begin
    o.push_back(b[k]);
    if (b[k] == last) run++; else begin run = 1; last = b[k]; end
    if (run == 5) begin o.push_back(1 - last); last = 1 - last; run = 1; end
  end
  return o;
endfunction

// destuffing receiver state, shared by the node models
class can_rxs;
  iq bits; int run = 0, last = -1, need = 19, serr = 0;
  function void add(bit v);
    if (run == 5) begin if (v == last) serr++; run = 1; last = v; return; end
    bits.push_back(v);
    if (v == last) run++; else begin run = 1; last = v; end
    if (bits.size() == 19) need = 19 + 8 * get_msb(bits, 15, 4) + 15;
  endfunction
  function bit done(); return bits.size() >= need; endfunction
  // identifier, CRC ok, data bytes
  function iq frame();
    iq f, h; int n = get_msb(bits, 15, 4);
    for (int k = 0; k < bits.size() - 15; k++) h.push_back(bits[k]);
    f.push_back(get_msb(bits, 1, 11)); f.push_back(get_msb(bits, bits.size() - 15, 15) == can_crc15(h));
    for (int k = 0; k < n; k++) f.push_back(get_msb(bits, 19 + 8 * k, 8));
    return f;
  endfunction
endclass

function automatic iq can_want(int id, iq data); iq f; f.push_back(id); f.push_back(1); foreach (data[k]) f.push_back(data[k]); return f; endfunction

// the other node on an open-drain bus: receives at 75 % of each bit and acknowledges
class can_mon;
  int p, n; real T; bit ack, stopped; iq last; sq errors;
  function new(int pin, real bitrate, bit a); p = pin; T = 1.0e9 / bitrate; ack = a; endfunction
  task automatic run();
    forever begin
      can_rxs r = new(); real t0; int k = 0;
      wait_level(p, 1, stopped); wait_level(p, 0, stopped); if (stopped) return;
      t0 = now_ns();
      while (!r.done()) begin until_ns(t0 + (k + 0.75) * T); r.add(line(p)); k++; end
      if (r.serr) errors.push_back("stuff error");
      until_ns(t0 + (k + 0.75) * T); k++; if (!line(p)) errors.push_back("CRC delimiter not recessive");
      until_ns(t0 + k * T); k++; if (ack) bv.pull_low(p, 1);
      until_ns(t0 + k * T); bv.pull_low(p, 0);
      repeat (8) begin until_ns(t0 + (k + 0.75) * T); k++; if (!line(p)) errors.push_back("ACK delimiter or EOF not recessive"); end
      last = r.frame(); n++;
    end
  endtask
endclass

// Send one frame as the other node. acked: ACK slot dominant at 75 %. ack_ok: the ACK is right wherever a node
// may sample (50 to 90 % of the bit) in the CRC delimiter, the ACK slot and the ACK delimiter.
task automatic can_send(int p, int id, iq data, real T, bit bad_crc, output bit acked, output bit ack_ok);
  iq b = can_bits(id, data), s; real t0 = now_ns(); int n;
  if (bad_crc) b[b.size() - 1] ^= 1;
  s = can_stuff(b); n = s.size(); acked = 0; ack_ok = 1;
  foreach (s[k]) begin bv.pull_low(p, s[k] == 0); until_ns(t0 + (k + 1) * T); end
  bv.pull_low(p, 0);
  for (int k = 0; k < 3; k++) for (int j = 25; j <= 45; j++) begin
    until_ns(t0 + (n + k + j / 50.0) * T);
    if (line(p) != (k != 1)) ack_ok = 0;
    if (k == 1 && j == 37) acked = !line(p);
  end
  until_ns(t0 + (n + 12) * T);
endtask

// A second node behind its own transceiver: bus = chip TX and node TX. It starts with the chip's start of frame,
// arbitrates, backs off when it loses and then receives and acknowledges.
class can_arb_node;
  int tx, rx, lost_at = -1; real T; iq stream, frame, schip, snode; bit node = 1, done, stopped; sq errors;
  function new(int t, int r, int id, iq data, real bitrate);
    tx = t; rx = r; T = 1.0e9 / bitrate; stream = can_stuff(can_bits(id, data)); repeat (10) stream.push_back(1); bv.drive(rx, 1);
  endfunction
  task automatic link(); while (!stopped) begin bv.drive(rx, line(tx) & node); wait_ns(10); end bv.drive(rx, 1); endtask
  task automatic run();
    can_rxs r = new(); real t0; int n = 0;
    wait_level(tx, 1, stopped); wait_level(tx, 0, stopped); if (stopped) return;
    t0 = now_ns();
    while (!r.done()) begin
      bit c, v; int had = r.bits.size();
      until_ns(t0 + n * T); node = (lost_at < 0 && n < stream.size()) ? stream[n][0] : 1'b1;
      until_ns(t0 + (n + 0.75) * T);
      c = line(tx); v = c & node; schip.push_back(c); snode.push_back(node); n++;
      r.add(v);
      if (r.bits.size() > had && lost_at < 0 && had <= 12 && node && !v) lost_at = n - 1;
    end
    if (r.serr) errors.push_back("stuff error");
    frame = r.frame();
    until_ns(t0 + n * T); node = 1;
    until_ns(t0 + (n + 1) * T); node = (lost_at < 0);
    until_ns(t0 + (n + 2) * T); node = 1;
    for (int k = 0; k < 8; k++) begin until_ns(t0 + (n + 2.75 + k) * T); schip.push_back(line(tx)); snode.push_back(1); end
    done = 1;
  endtask
endclass

// ---------------- SW-DP target (ADIv5): DPIDR at 0, a read/write register at 8 ----------------
class swd_target;
  int clk, dio; int unsigned dpidr = 32'h2BA01477, r8 = 0; sq errors; int n; bit stopped;
  function new(int c, int d); clk = c; dio = d; endfunction
  task automatic rise(); wait_level(clk, 0, stopped); wait_level(clk, 1, stopped); endtask
  function void put(bit v); if (bv.uio_oe[dio]) errors.push_back("bus fight on SWDIO"); bv.drive(dio, v); endfunction
  task automatic run();
    forever begin
      bit q[8]; int addr; int unsigned v;
      rise(); if (stopped) return;
      if (!line(dio)) continue;
      q[0] = 1; for (int k = 1; k < 8; k++) begin rise(); q[k] = line(dio); end
      if (stopped) return;
      addr = (q[4] << 3) | (q[3] << 2);
      if (q[5] != (q[1] ^ q[2] ^ q[3] ^ q[4]) || q[6] || !q[7]) begin errors.push_back("bad request"); continue; end
      rise();
      rise(); put(1); rise(); put(0); rise(); put(0);       // ACK OK, first bit first
      if (q[2]) begin
        v = addr == 0 ? dpidr : (addr == 8 ? r8 : 0);
        for (int k = 0; k < 32; k++) begin rise(); put(v[k]); end
        rise(); put(^v); rise(); bv.release_pin(dio);
      end else begin
        rise(); bv.release_pin(dio);
        for (int k = 0; k < 32; k++) begin rise(); v[k] = line(dio); end
        rise();
        if (line(dio) != ^v) errors.push_back("write parity"); else if (addr == 8) r8 = v; else errors.push_back("write to a read-only register");
      end
      n++;
    end
  endtask
endclass

// ---------------- 1-Wire device at standard speed (DS18B20-like scratchpad) ----------------
function automatic int crc8_maxim(iq d);                    // x^8 + x^5 + x^4 + 1, LSB first
  int c = 0;
  foreach (d[i]) for (int k = 0; k < 8; k++) c = ((c ^ (d[i] >> k)) & 1) ? ((c >> 1) ^ 8'h8C) : (c >> 1);
  return c;
endfunction
class ow_dev;
  int p; bit present = 1, stopped; iq scratch = '{8'h50, 8'h05, 8'h4B, 8'h46, 8'h7F, 8'hFF, 8'h0C, 8'h10}, got; sq errors;
  function new(int pin); p = pin; endfunction
  function iq pad(); iq r = scratch; r.push_back(crc8_maxim(scratch)); return r; endfunction
  // one time slot; send: -1 receives a bit, else the bit to send. rst: the low pulse was a reset.
  task automatic slot(int send, output bit b, output bit rst);
    real t0, low, tr = -1;
    rst = 0; b = 0;
    wait_level(p, 0, stopped); if (stopped) begin rst = 1; return; end
    t0 = now_ns();
    if (send == 0) begin bv.pull_low(p, 1); wait_ns(30000); bv.pull_low(p, 0); wait_level(p, 1, stopped); tr = now_ns(); end
    else begin
      while (now_ns() - t0 < 30000) begin wait_ns(50); if (tr < 0 && line(p)) tr = now_ns(); end
      b = line(p);                                          // sampled 30 us into the slot
      if (tr < 0) begin wait_level(p, 1, stopped); tr = now_ns(); end
    end
    low = tr - t0;
    if (low >= 400000) begin rst = 1; return; end
    if (send < 0 && !((low >= 1000 && low <= 15000) || (low >= 60000 && low <= 120000))) errors.push_back($sformatf("write slot low %0.0f ns", low));
    if (send >= 0 && !(low >= 1000 && low <= (send ? 15000 : 45000))) errors.push_back($sformatf("read slot low %0.0f ns", low));
  endtask
  task automatic byte_in(output int v, output bit rst);
    bit b; v = 0;
    for (int k = 0; k < 8; k++) begin slot(-1, b, rst); if (rst) return; v |= b << k; end
  endtask
  task automatic transaction(output bit rst);
    int v; bit b; iq w, o;
    rst = 0;
    if (!present) return;
    wait_ns(30000); bv.pull_low(p, 1); wait_ns(120000); bv.pull_low(p, 0); wait_level(p, 1, stopped);
    byte_in(v, rst); if (rst) return;
    if (v != 8'hCC) begin errors.push_back("ROM command"); return; end
    byte_in(v, rst); if (rst) return;
    if (v == 8'h4E) begin
      repeat (3) begin byte_in(v, rst); if (rst) return; w.push_back(v); end
      foreach (w[k]) scratch[2 + k] = w[k];
      got = w;
    end else if (v == 8'hBE) begin
      o = pad();
      foreach (o[k]) for (int j = 0; j < 8; j++) begin slot((o[k] >> j) & 1, b, rst); if (rst) return; end
    end else errors.push_back("function command");
  endtask
  task automatic run();
    forever begin
      real t0; bit again = 1;
      wait_level(p, 0, stopped); t0 = now_ns(); wait_level(p, 1, stopped); if (stopped) return;
      if (now_ns() - t0 < 480000) continue;
      while (again && !stopped) transaction(again);
    end
  endtask
endclass

// ---------------- PS/2 keyboard on open-drain lines, both directions ----------------
class ps2_kbd;
  int data, clk, leds = -1; iq queue, cmds; sq errors; bit stopped, want_leds; real low_since = -1;
  localparam real HALF = 30000.0;
  function new(int d, int c); data = d; clk = c; endfunction
  task automatic watch();                                   // when the host pulled CLK low
    while (!stopped) begin
      if (!line(clk) && !bv.m_low[clk]) begin if (low_since < 0) low_since = now_ns(); end else low_since = -1;
      wait_ns(500);
    end
  endtask
  task automatic pulse(); bv.pull_low(clk, 1); wait_ns(HALF); bv.pull_low(clk, 0); endtask
  task automatic send_frame(int b);
    bit f[11]; f[0] = 0; for (int k = 0; k < 8; k++) f[k + 1] = (b >> k) & 1; f[9] = ~^(b & 8'hFF); f[10] = 1;
    foreach (f[k]) begin bv.pull_low(data, !f[k]); wait_ns(HALF / 2); pulse(); wait_ns(HALF / 2); end
    bv.pull_low(data, 0); wait_ns(2 * HALF);
  endtask
  task automatic receive(output int b);
    bit f[10];
    foreach (f[k]) begin wait_ns(HALF / 2); pulse(); #1ps; f[k] = line(data); wait_ns(HALF / 2); end
    b = 0; for (int k = 0; k < 8; k++) b |= f[k] << k;
    if (f[8] != ~^(b & 8'hFF)) errors.push_back("parity of a host byte");
    if (!f[9]) errors.push_back("stop bit of a host byte");
    bv.pull_low(data, 1); wait_ns(HALF / 2); pulse(); wait_ns(HALF / 2); bv.pull_low(data, 0); wait_ns(2 * HALF);
  endtask
  task automatic run();
    while (!stopped) begin
      if (!line(clk)) begin
        real t0 = low_since < 0 ? now_ns() : low_since; int b;
        wait_level(clk, 1, stopped); if (stopped) return;
        #1ps; if (line(data)) continue;                     // inhibit only
        if (now_ns() - t0 < 100000) errors.push_back("inhibit shorter than 100 us");
        receive(b); cmds.push_back(b);
        if (want_leds) begin leds = b; want_leds = 0; queue.push_front(8'hFA); end
        else if (b == 8'hFF) begin queue.push_front(8'hAA); queue.push_front(8'hFA); end
        else if (b == 8'hED) begin want_leds = 1; queue.push_front(8'hFA); end
        else queue.push_front(8'hFE);
      end else if (queue.size() && line(data)) begin
        wait_ns(50000);
        if (line(clk)) send_frame(queue.pop_front());
      end else wait_ns(1000);
    end
    bv.pull_low(data, 0); bv.pull_low(clk, 0);
  endtask
endclass
