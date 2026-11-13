//      // verilator_coverage annotation
        // Shared pieces of the system bench: the board handle, timing helpers, number lists, the checker,
        // coverage, CRCs written from the standards, and the host SPI agent.
        
        typedef int iq[$];
        typedef string sq[$];
        
        virtual sys_if bv;                       // the board (set by the base test)
        pemu_coverage  cov;
        int            n_checks, n_err;
 000020 real           f_clk_hz = 50.0e6;
        
        // ---------------- helpers ----------------
 026954 function automatic bit line(int p); return bv.lines[p]; endfunction
        
 020794 task automatic wait_ns(real ns); #(ns * 1ns); endtask
        
 030770 task automatic clks(int n); repeat (n) @(posedge bv.clk); endtask
        
        // Wait until pin p reads v (or stop is set; returns at once then).
 000792 task automatic wait_level(int p, bit v, ref bit stop);
 001132   while (bv.lines[p] !== v) begin
~001132     if (stop) return;
 001132     @(bv.lines);
          end
        endtask
        
 000111 function automatic sq split(string s, byte sep);
 000111   sq r; int a = 0;
 008782   for (int k = 0; k <= s.len(); k++)
 007131     if (k == s.len() || s[k] == sep) begin r.push_back(s.substr(a, k - 1)); a = k + 1; end
 000111   return r;
        endfunction
        
 000082 function automatic iq ints(string s);
 000082   iq r; sq t = split(s, ",");
~001477   foreach (t[k]) if (t[k].len() > 0) r.push_back(t[k].atoi());
 000082   return r;
        endfunction
        
 000002 function automatic string join_ints(iq v);
 000002   string s = "";
 000010   foreach (v[k]) s = (k == 0) ? $sformatf("%0d", v[k]) : {s, $sformatf(",%0d", v[k])};
 000002   return s;
        endfunction
        
%000000 function automatic string hexq(iq v);
%000000   string s = "[";
%000000   foreach (v[k]) s = {s, (k ? " " : ""), $sformatf("%02h", v[k])};
%000000   return {s, "]"};
        endfunction
        
 000020 function automatic void py(string code);
~000020   if (py_exec(code) != 0) `uvm_fatal("PY", {"Python call failed: ", code})
        endfunction
        
        // ---------------- checker ----------------
 000058 function automatic void check_int(string what, longint got, longint exp);
 000058   n_checks++;
~000058   if (got !== exp) begin
%000000     n_err++;
%000000     `uvm_error("CHK", $sformatf("%s: got %0h expected %0h", what, got, exp))
          end
        endfunction
        
 000054 function automatic void check_q(string what, iq got, iq exp);
 000054   n_checks++;
~000054   if (got != exp) begin
%000000     n_err++;
%000000     `uvm_error("CHK", $sformatf("%s: got %s expected %s", what, hexq(got), hexq(exp)))
          end
        endfunction
        
 000019 function automatic void check_true(string what, bit ok, string detail = "");
 000019   n_checks++;
~000019   if (!ok) begin n_err++; `uvm_error("CHK", {what, detail == "" ? "" : ": ", detail}) end
        endfunction
        
        // ---------------- CRCs from the standards ----------------
        // USB CRC16 (USB 2.0 8.3.5): x^16 + x^15 + x^2 + 1, LSB first, start all ones, result inverted
 000012 function automatic int usb_crc16(iq data);
 000012   int crc = 16'hFFFF;
 000528   foreach (data[i]) for (int k = 0; k < 8; k++)
 000528     crc = ((crc ^ (data[i] >> k)) & 1) ? ((crc >> 1) ^ 16'hA001) : (crc >> 1);
 000012   return crc ^ 16'hFFFF;
        endfunction
        
        // Ethernet frame check sequence (IEEE 802.3 CRC-32, reflected, start all ones, result inverted)
 000017 function automatic int unsigned crc32(iq data);
 000017   int unsigned crc = 32'hFFFFFFFF;
 001164   foreach (data[i]) begin
 001164     crc ^= data[i] & 8'hFF;
 009312     for (int k = 0; k < 8; k++) crc = (crc & 1) ? ((crc >> 1) ^ 32'hEDB88320) : (crc >> 1);
          end
 000017   return ~crc;
        endfunction
        
        // ---------------- host SPI agent (the demo board's controller) ----------------
        localparam int REG_CTRL = 0, REG_CMD = 1, REG_IRQ = 2, REG_STATUS = 3;
        
 000020 class host_agent;
 000020   int half = 4;                   // SCK half period in clocks (the fastest the chip allows)
          int enabled;
        
 371744   task automatic hclk(int n); repeat (n) @(negedge bv.clk); endtask
        
 000906   task automatic xfer(iq tx, output iq rx, input int stop_bits = 0);
 000906     int bits = 0;
 000906     rx.delete();
 000906     @(negedge bv.clk); bv.h_csn = 0; hclk(half);
~005582     foreach (tx[b]) begin
 005582       int r = 0;
 044656       for (int k = 7; k >= 0; k--) begin
 044656         bv.h_mosi = (tx[b] >> k) & 1;
 044656         hclk(half);
 044656         r = (r << 1) | bv.uo_out[0];            // MISO sampled just before the rising edge
 044656         bv.h_sck = 1; hclk(half); bv.h_sck = 0;
 044656         bits++;
~044656         if (stop_bits > 0 && bits >= stop_bits) break;
              end
 005582       rx.push_back(r & 8'hFF);
~005582       if (stop_bits > 0 && bits >= stop_bits) break;
            end
 000906     hclk(half); bv.h_csn = 1; hclk(2 * half);
          endtask
        
 000320   function automatic iq words_out(int cmd, int addr, iq vals, bit with_addr);
 000320     iq d; d.push_back(cmd); if (with_addr) d.push_back(addr);
 001110     foreach (vals[k]) begin d.push_back((vals[k] >> 8) & 8'hFF); d.push_back(vals[k] & 8'hFF); end
 000320     return d;
          endfunction
        
 000586   function automatic iq words_in(iq r, int skip, int n);
 000890     iq w; for (int k = 0; k < n; k++) w.push_back((r[skip + 2 * k] << 8) | r[skip + 2 * k + 1]);
 000586     return w;
          endfunction
        
 000171   task automatic wr(int addr, iq vals); iq r; xfer(words_out(8'h10, addr, vals, 1), r); endtask
 000142   task automatic wr1(int addr, int v); iq q; q.push_back(v); wr(addr, q); endtask
 000465   task automatic rd(int addr, int n, output iq vals);
 000930     iq tx, r; tx.push_back(8'h20); tx.push_back(addr); repeat (2 * n) tx.push_back(0);
 000465     xfer(tx, r); vals = words_in(r, 2, n);
          endtask
 000465   task automatic rd1(int addr, output int v); iq q; rd(addr, 1, q); v = q[0]; endtask
 000032   task automatic write_imem(int addr, iq vals); iq r; xfer(words_out(8'h50, addr, vals, 1), r); endtask
 000008   task automatic read_imem(int addr, int n, output iq vals);
 000608     iq tx, r; tx.push_back(8'h60); tx.push_back(addr); repeat (2 * n) tx.push_back(0);
 000008     xfer(tx, r); vals = words_in(r, 2, n);
          endtask
 000117   task automatic push(int eng, iq vals); iq r; xfer(words_out(8'h30 | eng, 0, vals, 0), r); endtask
 000113   task automatic pop(int eng, int n, output iq vals);
 000242     iq tx, r; tx.push_back(8'h40 | eng); repeat (2 * n) tx.push_back(0);
 000113     xfer(tx, r); vals = words_in(r, 1, n);
          endtask
        
 000027   task automatic start(int mask);
 000027     wr1(REG_CMD, (mask << 4) | mask);
 000027     enabled |= mask;
 000027     wr1(REG_CTRL, enabled);
          endtask
 000050   task automatic stop(int mask); enabled &= ~mask; wr1(REG_CTRL, enabled); endtask
        
          // push with flow control: wait for space in the TX FIFO before each word, as host firmware does
 000030   task automatic push_flow(int eng, iq vals);
~000111     foreach (vals[k]) begin
 000111       int st; iq one;
~000111       forever begin rd1(REG_STATUS, st); if (!((st >> eng) & 1)) break; clks(50); end
 000111       one.push_back(vals[k]); push(eng, one);
            end
          endtask
        
          // pop n words, waiting for each one (polls STATUS like host firmware)
 000028   task automatic pop_wait(int eng, int n, output iq vals, input int timeout_cycles = 2000000);
 000028     int waited = 0;
 000028     vals.delete();
 000072     for (int k = 0; k < n; k++) begin
 000072       int st; iq one;
 000141       forever begin
 000141         rd1(REG_STATUS, st);
~000141         if ((st >> (4 + eng)) & 1) break;
 000141         clks(200); waited += 200;
~000141         if (waited > timeout_cycles) return;
              end
 000072       pop(eng, 1, one); vals.push_back(one[0]);
            end
          endtask
        
 000020   task automatic host_err(output int e); int st; rd1(REG_STATUS, st); e = (st >> 12) & 1; endtask
        
          // Load a program: 'imem_addr|words|reg_base|regs|ev_addr|ev' from sys_py.load()
 000029   task automatic load(int eng, string pycall);
 000029     sq f = split(py_eval_str(pycall), "|");
 000029     stop(1 << eng);
 000029     write_imem(f[0].atoi(), ints(f[1]));
 000029     wr(f[2].atoi(), ints(f[3]));
 000029     wr1(f[4].atoi(), f[5].atoi());
          endtask
        endclass
        
 000011 function automatic bit eq(iq a, iq b); return a == b; endfunction
        
