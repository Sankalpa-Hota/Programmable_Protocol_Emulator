// Shared pieces of the system bench: the board handle, timing helpers, number lists, the checker,
// coverage, CRCs written from the standards, and the host SPI agent.

typedef int iq[$];
typedef string sq[$];

virtual sys_if bv;                       // the board (set by the base test)
pemu_coverage  cov;
int            n_checks, n_err;
real           f_clk_hz = 50.0e6;

// ---------------- helpers ----------------
function automatic bit line(int p); return bv.lines[p]; endfunction

task automatic wait_ns(real ns); #(ns * 1ns); endtask

task automatic clks(int n); repeat (n) @(posedge bv.clk); endtask

// Wait until pin p reads v (or stop is set; returns at once then).
task automatic wait_level(int p, bit v, ref bit stop);
  while (bv.lines[p] !== v) begin
    if (stop) return;
    @(bv.lines);
  end
endtask

function automatic sq split(string s, byte sep);
  sq r; int a = 0;
  for (int k = 0; k <= s.len(); k++)
    if (k == s.len() || s[k] == sep) begin r.push_back(s.substr(a, k - 1)); a = k + 1; end
  return r;
endfunction

function automatic iq ints(string s);
  iq r; sq t = split(s, ",");
  foreach (t[k]) if (t[k].len() > 0) r.push_back(t[k].atoi());
  return r;
endfunction

function automatic string join_ints(iq v);
  string s = "";
  foreach (v[k]) s = (k == 0) ? $sformatf("%0d", v[k]) : {s, $sformatf(",%0d", v[k])};
  return s;
endfunction

function automatic string hexq(iq v);
  string s = "[";
  foreach (v[k]) s = {s, (k ? " " : ""), $sformatf("%02h", v[k])};
  return {s, "]"};
endfunction

function automatic void py(string code);
  if (py_exec(code) != 0) `uvm_fatal("PY", {"Python call failed: ", code})
endfunction

// ---------------- checker ----------------
function automatic void check_int(string what, longint got, longint exp);
  n_checks++;
  if (got !== exp) begin
    n_err++;
    `uvm_error("CHK", $sformatf("%s: got %0h expected %0h", what, got, exp))
  end
endfunction

function automatic void check_q(string what, iq got, iq exp);
  n_checks++;
  if (got != exp) begin
    n_err++;
    `uvm_error("CHK", $sformatf("%s: got %s expected %s", what, hexq(got), hexq(exp)))
  end
endfunction

function automatic void check_true(string what, bit ok, string detail = "");
  n_checks++;
  if (!ok) begin n_err++; `uvm_error("CHK", {what, detail == "" ? "" : ": ", detail}) end
endfunction

// ---------------- CRCs from the standards ----------------
// USB CRC16 (USB 2.0 8.3.5): x^16 + x^15 + x^2 + 1, LSB first, start all ones, result inverted
function automatic int usb_crc16(iq data);
  int crc = 16'hFFFF;
  foreach (data[i]) for (int k = 0; k < 8; k++)
    crc = ((crc ^ (data[i] >> k)) & 1) ? ((crc >> 1) ^ 16'hA001) : (crc >> 1);
  return crc ^ 16'hFFFF;
endfunction

// Ethernet frame check sequence (IEEE 802.3 CRC-32, reflected, start all ones, result inverted)
function automatic int unsigned crc32(iq data);
  int unsigned crc = 32'hFFFFFFFF;
  foreach (data[i]) begin
    crc ^= data[i] & 8'hFF;
    for (int k = 0; k < 8; k++) crc = (crc & 1) ? ((crc >> 1) ^ 32'hEDB88320) : (crc >> 1);
  end
  return ~crc;
endfunction

// ---------------- host SPI agent (the demo board's controller) ----------------
localparam int REG_CTRL = 0, REG_CMD = 1, REG_IRQ = 2, REG_STATUS = 3;

class host_agent;
  int half = 4;                   // SCK half period in clocks (the fastest the chip allows)
  int enabled;

  task automatic hclk(int n); repeat (n) @(negedge bv.clk); endtask

  task automatic xfer(iq tx, output iq rx, input int stop_bits = 0);
    int bits = 0;
    rx.delete();
    @(negedge bv.clk); bv.h_csn = 0; hclk(half);
    foreach (tx[b]) begin
      int r = 0;
      for (int k = 7; k >= 0; k--) begin
        bv.h_mosi = (tx[b] >> k) & 1;
        hclk(half);
        r = (r << 1) | bv.uo_out[0];            // MISO sampled just before the rising edge
        bv.h_sck = 1; hclk(half); bv.h_sck = 0;
        bits++;
        if (stop_bits > 0 && bits >= stop_bits) break;
      end
      rx.push_back(r & 8'hFF);
      if (stop_bits > 0 && bits >= stop_bits) break;
    end
    hclk(half); bv.h_csn = 1; hclk(2 * half);
  endtask

  function automatic iq words_out(int cmd, int addr, iq vals, bit with_addr);
    iq d; d.push_back(cmd); if (with_addr) d.push_back(addr);
    foreach (vals[k]) begin d.push_back((vals[k] >> 8) & 8'hFF); d.push_back(vals[k] & 8'hFF); end
    return d;
  endfunction

  function automatic iq words_in(iq r, int skip, int n);
    iq w; for (int k = 0; k < n; k++) w.push_back((r[skip + 2 * k] << 8) | r[skip + 2 * k + 1]);
    return w;
  endfunction

  task automatic wr(int addr, iq vals); iq r; xfer(words_out(8'h10, addr, vals, 1), r); endtask
  task automatic wr1(int addr, int v); iq q; q.push_back(v); wr(addr, q); endtask
  task automatic rd(int addr, int n, output iq vals);
    iq tx, r; tx.push_back(8'h20); tx.push_back(addr); repeat (2 * n) tx.push_back(0);
    xfer(tx, r); vals = words_in(r, 2, n);
  endtask
  task automatic rd1(int addr, output int v); iq q; rd(addr, 1, q); v = q[0]; endtask
  task automatic write_imem(int addr, iq vals); iq r; xfer(words_out(8'h50 | ((addr >> 6) & 3), ((addr >> 2) & 8'hC0) | (addr & 63), vals, 1), r); endtask
  task automatic read_imem(int addr, int n, output iq vals);
    iq tx, r; tx.push_back(8'h60 | ((addr >> 6) & 3)); tx.push_back(((addr >> 2) & 8'hC0) | (addr & 63)); repeat (2 * n) tx.push_back(0);
    xfer(tx, r); vals = words_in(r, 2, n);
  endtask
  task automatic push(int eng, iq vals); iq r; xfer(words_out(8'h30 | eng, 0, vals, 0), r); endtask
  task automatic pop(int eng, int n, output iq vals);
    iq tx, r; tx.push_back(8'h40 | eng); repeat (2 * n) tx.push_back(0);
    xfer(tx, r); vals = words_in(r, 1, n);
  endtask

  task automatic start(int mask);
    wr1(REG_CMD, (mask << 4) | mask);
    enabled |= mask;
    wr1(REG_CTRL, enabled);
  endtask
  task automatic stop(int mask); enabled &= ~mask; wr1(REG_CTRL, enabled); endtask

  // push with flow control: wait for space in the TX FIFO before each word, as host firmware does
  task automatic push_flow(int eng, iq vals);
    foreach (vals[k]) begin
      int st; iq one;
      forever begin rd1(REG_STATUS, st); if (!((st >> eng) & 1)) break; clks(50); end
      one.push_back(vals[k]); push(eng, one);
    end
  endtask

  // pop n words, waiting for each one (polls STATUS like host firmware)
  task automatic pop_wait(int eng, int n, output iq vals, input int timeout_cycles = 2000000);
    int waited = 0;
    vals.delete();
    for (int k = 0; k < n; k++) begin
      int st; iq one;
      forever begin
        rd1(REG_STATUS, st);
        if ((st >> (4 + eng)) & 1) break;
        clks(200); waited += 200;
        if (waited > timeout_cycles) return;
      end
      pop(eng, 1, one); vals.push_back(one[0]);
    end
  endtask

  task automatic host_err(output int e); int st; rd1(REG_STATUS, st); e = (st >> 12) & 1; endtask

  // Load a program: 'imem_addr|words|reg_base|regs|ev_addr|ev' from sys_py.load()
  task automatic load(int eng, string pycall);
    sq f = split(py_eval_str(pycall), "|");
    stop(1 << eng);
    write_imem(f[0].atoi(), ints(f[1]));
    wr(f[2].atoi(), ints(f[3]));
    wr1(f[4].atoi(), f[5].atoi());
  endtask
endclass

function automatic bit eq(iq a, iq b); return a == b; endfunction
