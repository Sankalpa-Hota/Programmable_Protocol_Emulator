//      // verilator_coverage annotation
        // Protocol agents (device models) for the system bench, each written from its standard.
        // An agent runs as a forked thread; stop() makes it leave its loop at the next pin change.
        
        // ---------------- UART (8N1) ----------------
        class uart_mon;
          int p; real bit_ns; iq bytes; sq errors; bit stopped;
 000002   function new(int pin, real baud); p = pin; bit_ns = 1.0e9 / baud; endfunction
 000002   task automatic run();
 000002     wait_level(p, 1, stopped);
 000012     forever begin
 000012       int v = 0;
~000012       wait_level(p, 0, stopped); if (stopped) return;          // start-bit edge
 000012       wait_ns($floor(bit_ns / 2));
~000012       if (line(p) != 0) begin errors.push_back("glitch: start bit not low in its middle"); continue; end
 000096       for (int k = 0; k < 8; k++) begin wait_ns($floor(bit_ns)); v |= line(p) << k; end
 000012       wait_ns($floor(bit_ns));
~000012       if (line(p) != 1) errors.push_back($sformatf("framing: stop bit low after byte %02h", v));
 000012       bytes.push_back(v);
~000012       wait_level(p, 1, stopped); if (stopped) return;
            end
          endtask
        endclass
        
 000008 task automatic uart_send(int p, iq data, real baud, int gap_bits = 1, bit stop_level = 1, int break_bits = 0);
 000008   real bit_ns = $floor(1.0e9 / baud);
 000008   bv.drive(p, 1); wait_ns(2 * bit_ns);
 000007   if (break_bits > 0) begin bv.drive(p, 0); wait_ns(break_bits * bit_ns); bv.drive(p, 1); wait_ns(2 * bit_ns); end
~000016   foreach (data[i]) begin
 000016     bv.drive(p, 0); wait_ns(bit_ns);
 000128     for (int k = 0; k < 8; k++) begin bv.drive(p, (data[i] >> k) & 1); wait_ns(bit_ns); end
 000016     bv.drive(p, stop_level); wait_ns(bit_ns);
 000016     bv.drive(p, 1); wait_ns(bit_ns * gap_bits);
          end
        endtask
        
        // ---------------- SPI peripheral, any mode ----------------
        class spi_periph;
          int sck, mosi, miso, cs, cpol, cpha; iq resp; iq last_frame; int nframes; sq errors; bit stopped;
 000004   function new(int sck_, int mosi_, int miso_, int cs_, int mode, iq r);
 000004     sck = sck_; mosi = mosi_; miso = miso_; cs = cs_; cpol = (mode >> 1) & 1; cpha = mode & 1; resp = r;
          endfunction
 000197   task automatic edge_wait(bit lead, output bit ok);
 000197     bit target = lead ? !cpol : cpol;
 000277     forever begin
~000469       if (stopped || line(cs) == 1) begin ok = 0; return; end
~000277       if (line(sck) == target) begin ok = 1; return; end
 000277       @(bv.lines);
            end
          endtask
 000004   task automatic run();
 000005     forever begin
 000005       iq frame; int nbyte = 0; bit ok = 1;
~000005       wait_level(cs, 1, stopped); wait_level(cs, 0, stopped); if (stopped) return;
~000005       if (line(sck) != cpol) errors.push_back($sformatf("SCK idle level %0d at CS fall, mode needs %0d", line(sck), cpol));
 000017       while (line(cs) == 0 && ok) begin
 000017         int r = resp[nbyte % resp.size()], rx = 0;
 000096         for (int k = 7; k >= 0; k--) begin
 000048           if (cpha == 0) begin
 000048             bv.drive(miso, (r >> k) & 1);
~000048             edge_wait(1, ok); if (!ok) break;
 000048             rx = (rx << 1) | line(mosi);
~000048             edge_wait(0, ok); if (!ok) break;
 000048           end else begin
~000048             edge_wait(1, ok); if (!ok) break;
 000048             bv.drive(miso, (r >> k) & 1);
~000048             edge_wait(0, ok); if (!ok) break;
 000048             rx = (rx << 1) | line(mosi);
                  end
                end
 000012         if (ok) begin frame.push_back(rx); nbyte++; end
              end
~000005       if (stopped) return;
 000005       last_frame = frame; nframes++;
            end
          endtask
 000004   function void stop(); stopped = 1; bv.release_pin(miso); endfunction
        endclass
        
        // ---------------- SPI controller (mode 0) driving the chip as a target ----------------
        class spi_ctl;
          int sck, mosi, miso, cs; real half;
 000001   function new(int sck_, int mosi_, int miso_, int cs_, real half_ns);
 000001     sck = sck_; mosi = mosi_; miso = miso_; cs = cs_; half = half_ns;
 000001     bv.drive(cs, 1); bv.drive(sck, 0); bv.drive(mosi, 0);
          endfunction
 000005   task automatic frame(iq data, output iq got, input int bits = -1);
 000005     int n = 0;
 000005     got.delete();
 000005     bv.drive(cs, 0); wait_ns(2 * half);
~000008     foreach (data[i]) begin
 000008       int rx = 0;
 000068       for (int k = 7; k >= 0; k--) begin
~000068         if (bits >= 0 && n == bits) break;
 000068         bv.drive(mosi, (data[i] >> k) & 1); wait_ns(half);
 000068         rx = (rx << 1) | line(miso);
 000068         bv.drive(sck, 1); wait_ns(half); bv.drive(sck, 0);
 000068         n++;
              end
 000008       got.push_back(rx);
~000008       if (bits >= 0 && n == bits) break;
 000007       if (bits < 0) wait_ns(half);
            end
 000005     wait_ns(half); bv.drive(cs, 1); wait_ns(4 * half);
          endtask
        endclass
        
        // ---------------- I2C EEPROM target (256 bytes, optional clock stretching) ----------------
        class i2c_eeprom;
          int sda, scl, addr; int mem[256]; int ptr; real stretch_ns; sq log; bit stopped;
 000002   function new(int sda_, int scl_, int a, real stretch);
 000002     sda = sda_; scl = scl_; addr = a; stretch_ns = stretch;
 000512     foreach (mem[k]) mem[k] = 8'hFF;
          endfunction
 000289   task automatic wscl(bit v); wait_level(scl, v, stopped); endtask
 000002   task automatic run();
 000009     forever begin
~000009       wait_level(sda, 1, stopped); wait_level(sda, 0, stopped); if (stopped) return;
~000005       if (line(scl) != 1) continue;
 000009       log.push_back("S");
 000009       wscl(0);
 000009       transaction();
~000005       if (stopped) return;
            end
          endtask
          // 8 bits sampled while SCL is high; ev = "S" or "P" if a START or STOP happens instead
 000021   task automatic read_byte(output int v, output string ev);
 000021     v = 0; ev = "";
 000136     for (int k = 0; k < 8; k++) begin
 000136       bit b;
~000140       wscl(1); if (stopped) return;
 000136       b = line(sda);
 000228       while (line(scl) == 1) begin
~000232         if (stopped) return;
~000228         if (line(sda) != b) begin ev = (b == 0) ? "P" : "S"; return; end
 000228         @(bv.lines);
              end
 000136       v = (v << 1) | b;
            end
          endtask
 000001   task automatic watch_stop();
 000001     wscl(0);
 000001     forever begin
 000001       bit lv;
~000002       wscl(1); if (stopped) return;
 000001       lv = line(sda);
 000002       while (line(scl) == 1) begin
~000003         if (stopped) return;
~000002         if (line(sda) != lv) begin log.push_back(lv == 0 ? "P" : "S"); return; end
 000002         @(bv.lines);
              end
            end
          endtask
~000016   task automatic ack(bit a, int first_bit = -1);
 000016     wait_ns(50);
 000016     bv.pull_low(sda, a);
 000016     wscl(1); wscl(0);
 000008     if (stretch_ns > 0) begin
 000008       bv.pull_low(scl, 1);
 000008       wait_ns(50);
 000008       bv.pull_low(sda, first_bit < 0 ? 0 : (first_bit == 0));
 000008       wait_ns(stretch_ns);
 000008       bv.pull_low(scl, 0);
 000008     end else begin
 000008       wait_ns(50);
 000008       bv.pull_low(sda, 0);
            end
          endtask
 000002   task automatic send_bytes(bit first_ready);
 000004     forever begin
 000004       int v = mem[ptr]; bit a;
 000048       for (int k = 7; k >= 0; k--) begin
 000047         if (first_ready) first_ready = 0;
 000047         else begin wscl(0); wait_ns(50); bv.pull_low(sda, ((v >> k) & 1) == 0); end
 000048         wscl(1);
              end
 000004       wscl(0); wait_ns(50); bv.pull_low(sda, 0);
 000004       wscl(1);
 000004       a = (line(sda) == 0);
 000004       log.push_back($sformatf("r %02h=%02h %s", ptr, v, a ? "A" : "NA"));
 000004       ptr = (ptr + 1) & 8'hFF;
~000004       if (!a || stopped) return;
            end
          endtask
 000005   task automatic transaction();
 000005     bit first = 1, got_ptr = 0;
 000016     forever begin
 000016       int v; string ev;
~000021       read_byte(v, ev); if (stopped) return;
~000017       if (ev != "") begin
%000000         log.push_back(ev);
~000002         if (ev == "P") return;
%000000         first = 1; wscl(0); continue;            // repeated START
              end
~000010       if (first) begin
%000000         first = 0;
~000006         if ((v >> 1) != addr) begin log.push_back($sformatf("addr %02h NACK", v >> 1)); watch_stop(); return; end
%000000         log.push_back($sformatf("addr %02h %s", v >> 1, (v & 1) ? "R" : "W"));
~000004         if (v & 1) begin
%000000           ack(1, (mem[ptr] >> 7) & 1);
%000000           send_bytes(stretch_ns > 0);
%000000           return;
                end
%000000         ack(1); got_ptr = 0; continue;
              end
 000006       if (!got_ptr) begin ptr = v; got_ptr = 1; log.push_back($sformatf("ptr %02h", v)); end
 000006       else begin mem[ptr] = v; log.push_back($sformatf("w %02h=%02h", ptr, v)); ptr = (ptr + 1) & 8'hFF; end
 000016       ack(1);
            end
          endtask
 000002   function void stop(); stopped = 1; bv.pull_low(sda, 0); bv.pull_low(scl, 0); endfunction
        endclass
        
        // ---------------- PS/2 device (device-clocked, odd parity) ----------------
 000004 task automatic ps2_send(int data_pin, int clk_pin, int b, real period_ns = 60000.0, bit bad_parity = 0);
 000004   int ones = $countones(b & 8'hFF);
 000004   int parity = 1 ^ (ones & 1);
 000004   int bits[11];
 000004   real half = $floor(period_ns / 2), q = $floor(half / 2);
 000003   if (bad_parity) parity ^= 1;
 000032   bits[0] = 0; for (int k = 0; k < 8; k++) bits[k + 1] = (b >> k) & 1; bits[9] = parity; bits[10] = 1;
 000044   foreach (bits[i]) begin
 000044     bv.drive(data_pin, bits[i]); wait_ns(q);
 000044     bv.drive(clk_pin, 0); wait_ns(half);
 000044     bv.drive(clk_pin, 1); wait_ns(half - q);
          end
 000004   bv.drive(data_pin, 1);
 000004   wait_ns(2 * period_ns);
        endtask
        
        // ---------------- WS2812 LED data line ----------------
        class ws2812_mon;
          int p; iq frames[8]; int nfr; int cur_bits[$]; sq errors; bit stopped;
 000001   function new(int pin); p = pin; endfunction
 000001   task automatic run();
 000001     realtime last_rise = -1, t_rise, high;
 000096     forever begin
~000096       wait_level(p, 1, stopped); if (stopped) return;
 000096       t_rise = $realtime;
 000095       if (last_rise >= 0) begin
 000095         realtime period = (t_rise - last_rise) / 1ns;
~000001         if (period > 50000) begin if (frames[nfr].size() > 0 && nfr < 7) nfr++; end
~000094         else if (!(period >= 650 && period <= 1850)) errors.push_back($sformatf("bit period %0.0f ns", period));
              end
 000096       last_rise = t_rise;
~000096       wait_level(p, 0, stopped); if (stopped) return;
 000096       high = ($realtime - t_rise) / 1ns;
 000057       if (high >= 250 && high <= 550) cur_bits.push_back(0);
~000039       else if (high >= 650 && high <= 950) cur_bits.push_back(1);
%000000       else errors.push_back($sformatf("high time %0.0f ns", high));
 000084       if (cur_bits.size() == 8) begin
 000096         int v = 0; foreach (cur_bits[k]) v = (v << 1) | cur_bits[k];
 000012         frames[nfr].push_back(v); cur_bits.delete();
              end
            end
          endtask
        endclass
        
        // ---------------- JTAG TAP (IEEE 1149.1), 4-bit IR: IDCODE 0001, BYPASS 1111 ----------------
        class jtag_tap;
          typedef enum {TLR, RTI, SDS, CDR, SDR, E1D, PDR, E2D, UDR, SIS, CIR, SIR, E1I, PIR, E2I, UIR} st_e;
 000001   int tck, tms, tdi, tdo; int unsigned idcode; st_e state = TLR; int ir = 1, ir_sh, dr_len = 32;
          longint unsigned dr; bit stopped;
 000001   function new(int tck_, int tms_, int tdi_, int tdo_, int unsigned id);
 000001     tck = tck_; tms = tms_; tdi = tdi_; tdo = tdo_; idcode = id; bv.drive(tdo, 1);
          endfunction
 000080   function st_e nxt(st_e s, bit m);
 000080     case (s)
%000000       TLR: return m ? TLR : RTI;  RTI: return m ? SDS : RTI;  SDS: return m ? SIS : CDR;
%000000       CDR: return m ? E1D : SDR;  SDR: return m ? E1D : SDR;  E1D: return m ? UDR : PDR;
%000000       PDR: return m ? E2D : PDR;  E2D: return m ? UDR : SDR;  UDR: return m ? SDS : RTI;
%000000       SIS: return m ? TLR : CIR;  CIR: return m ? E1I : SIR;  SIR: return m ? E1I : SIR;
%000000       E1I: return m ? UIR : PIR;  PIR: return m ? E2I : PIR;  E2I: return m ? UIR : SIR;
%000000       default: return m ? SDS : RTI;   // UIR
            endcase
          endfunction
 000001   task automatic run();
 000080     forever begin
 000080       bit m, d;
~000080       wait_level(tck, 0, stopped); wait_level(tck, 1, stopped); if (stopped) return;
 000080       m = line(tms); d = line(tdi);
 000041       if (state == SDR) dr = (dr >> 1) | (longint'(d) << (dr_len - 1));
 000035       else if (state == SIR) ir_sh = (ir_sh >> 1) | (d << 3);
 000080       state = nxt(state, m);
 000005       if (state == TLR) ir = 1;
 000002       else if (state == CDR) begin if (ir == 1) begin dr = idcode; dr_len = 32; end else begin dr = 0; dr_len = 1; end end
 000001       else if (state == CIR) ir_sh = 1;
 000071       else if (state == UIR) ir = ir_sh;
~000080       wait_level(tck, 0, stopped); if (stopped) return;
 000041       if (state == SDR) bv.drive(tdo, dr & 1);
 000035       else if (state == SIR) bv.drive(tdo, ir_sh & 1);
            end
          endtask
        endclass
        
        // ---------------- low-speed USB (USB 2.0 chapter 7) ----------------
        // line states: J = D- high (idle), K = D+ high, SE0 = both low, SE1 = both high
 000183 function automatic string usb_state(int dp, int dm);
~000181   if (line(dp) && line(dm)) return "SE1";
~000173   if (!line(dp) && !line(dm)) return "SE0";
 000183   return line(dp) ? "K" : "J";
        endfunction
        
        class usb_mon;
          int dp, dm; real t_bit; iq packets[16]; int npk; sq errors; bit stopped;
 000002   function new(int dp_, int dm_, real bitrate = 1.5e6); dp = dp_; dm = dm_; t_bit = 1.0e9 / bitrate; endfunction
 000002   task automatic run();
 000003     forever begin
 000003       realtime t[$]; string s[$]; realtime t_se0; real se0_bits;
~000021       while (usb_state(dp, dm) != "K") begin if (stopped) return; @(bv.lines); end
 000003       t.push_back($realtime / 1ns); s.push_back("K");
 000145       forever begin
 000145         string st;
~000148         @(bv.lines); if (stopped) return;
 000145         st = usb_state(dp, dm);
~000138         if (st == s[$]) continue;
 000145         t.push_back($realtime / 1ns); s.push_back(st);
~000138         if (st == "SE1") errors.push_back("SE1 (D+ and D- both high)");
~000135         if (st == "SE0") break;
              end
 000003       t_se0 = t[$];
~000003       while (usb_state(dp, dm) == "SE0") begin if (stopped) return; @(bv.lines); end
 000003       se0_bits = ($realtime / 1ns - t_se0) / t_bit;
~000003       if (!(se0_bits >= 1.5 && se0_bits <= 2.5)) errors.push_back($sformatf("end of packet SE0 lasted %0.2f bit times", se0_bits));
~000003       if (usb_state(dp, dm) != "J") errors.push_back({"line after SE0 is ", usb_state(dp, dm), ", not J"});
 000003       decode(t);
            end
          endtask
 000003   function void decode(realtime t[$]);
 000003     int raw[$], bits[$], ones = 0, k = 0, data[$], pid; int body[$];
 000138     for (int i = 0; i + 1 < t.size(); i++) begin
 000138       int n = $rtoi((t[i + 1] - t[i]) / t_bit + 0.5);
~000138       if (n < 1) begin errors.push_back("pulse shorter than one bit"); return; end
 000138       raw.push_back(0); repeat (n - 1) raw.push_back(1);
            end
 000224     while (k < raw.size()) begin
 000224       bits.push_back(raw[k]);
 000224       ones = raw[k] ? ones + 1 : 0;
 000218       if (ones == 6) begin
 000006         k++;
~000006         if (k < raw.size() && raw[k] != 0) errors.push_back("missing stuffed 0 after six 1s");
 000006         ones = 0;
              end
 000224       k++;
            end
~000003     if (bits.size() < 8 || bits[0:7] != '{0, 0, 0, 0, 0, 0, 0, 1}) begin errors.push_back("bad SYNC"); return; end
 000200     for (int i = 8; i < bits.size(); i++) body.push_back(bits[i]);
 000025     for (int i = 0; i + 8 <= body.size(); i += 8) begin
 000200       int v = 0; for (int j = 0; j < 8; j++) v |= body[i + j] << j; data.push_back(v);
            end
~000003     if (body.size() % 8) errors.push_back($sformatf("%0d bits after the last whole byte", body.size() % 8));
~000003     if (data.size() == 0) begin errors.push_back("no PID"); return; end
 000003     pid = data[0];
 000002     if ((pid >> 4) != ((~pid) & 4'hF)) errors.push_back($sformatf("PID check nibble wrong: %02h", pid));
 000003     data.pop_front();
 000002     if ((pid & 3) == 3) begin
 000002       int crc; iq pl;
~000002       if (data.size() < 2) begin errors.push_back("data packet without CRC16"); return; end
 000002       crc = data[data.size() - 2] | (data[data.size() - 1] << 8);
 000014       for (int i = 0; i + 2 < data.size(); i++) pl.push_back(data[i]);
~000002       if (crc != usb_crc16(pl)) errors.push_back($sformatf("CRC16 %04h, expected %04h", crc, usb_crc16(pl)));
 000002       data = pl;
            end
~000018     if (npk < 16) begin packets[npk].push_back(pid); foreach (data[i]) packets[npk].push_back(data[i]); npk++; end
          endfunction
        endclass
        
        // bits of a low-speed packet on D+ (1 = K), first bit first: SYNC, PID, data, CRC16 (data PIDs), stuffing, NRZI
 000006 function automatic iq usb_levels(int pid, iq data, bit crc_error);
 000006   iq raw, st, lv; iq body = data; int ones = 0, l = 0;
 000042   for (int k = 0; k < 7; k++) raw.push_back(0); raw.push_back(1);
 000048   for (int k = 0; k < 8; k++) raw.push_back((pid >> k) & 1);
 000005   if ((pid & 3) == 3) begin
 000005     int crc = usb_crc16(data) ^ (crc_error ? 1 : 0);
 000005     body.push_back(crc & 8'hFF); body.push_back((crc >> 8) & 8'hFF);
          end
 000288   foreach (body[i]) for (int k = 0; k < 8; k++) raw.push_back((body[i] >> k) & 1);
 000384   foreach (raw[i]) begin
 000384     st.push_back(raw[i]); ones = raw[i] ? ones + 1 : 0;
 000375     if (ones == 6) begin st.push_back(0); ones = 0; end
          end
 000393   foreach (st[i]) begin if (st[i] == 0) l ^= 1; lv.push_back(l); end
 000006   return lv;
        endfunction
        
 000006 task automatic usb_send(int dp, int dm, int pid, iq data, real bitrate = 1.5e6, bit crc_error = 0, bit no_eop = 0);
 000006   iq lv = usb_levels(pid, data, crc_error);
 000006   real t_bit = 1.0e9 / bitrate; realtime t0 = $realtime / 1ns; int k = 0;
~000393   foreach (lv[i]) begin
 000393     bv.drive(dp, lv[i]); bv.drive(dm, !lv[i]); k++;
 000393     wait_ns(t0 + k * t_bit - $realtime / 1ns);
          end
~000006   if (!no_eop) begin
 000006     bv.drive(dp, 0); bv.drive(dm, 0); k += 2; wait_ns(t0 + k * t_bit - $realtime / 1ns);
          end
 000006   bv.drive(dp, 0); bv.drive(dm, 1); k++; wait_ns(t0 + k * t_bit - $realtime / 1ns);
        endtask
        
        // ---------------- 10BASE-T (IEEE 802.3 clause 14) ----------------
        // line states: "+" (TD+ high, TD- low), "-" (TD+ low, TD- high), "0" silence, "X" both high
 002612 function automatic string eth_state(int p, int n);
~002612   if (line(p) && line(n)) return "X";
 002612   return line(p) ? "+" : (line(n) ? "-" : "0");
        endfunction
        
        class eth_mon;
          int p, n; real T; iq frames[8]; int nfr; real pstart[$], pwidth[$], idle_ns[$]; sq errors; bit stopped;
 000003   function new(int p_, int n_, real bit_ns = 100.0); p = p_; n = n_; T = bit_ns; endfunction
 000002   task automatic run();
 000008     forever begin
 000008       realtime t[$]; string s[$];
~000011       while (eth_state(p, n) == "0") begin if (stopped) return; @(bv.lines); end
 000008       t.push_back($realtime / 1ns); s.push_back(eth_state(p, n));
 002583       while (s[$] != "0") begin
 002583         string st;
~002583         @(bv.lines); if (stopped) return;
 002583         st = eth_state(p, n);
~002583         if (st == s[$]) continue;
 002583         t.push_back($realtime / 1ns); s.push_back(st);
~002583         if (st == "X") errors.push_back("TD+ and TD- both high");
              end
 000008       classify(t, s);
            end
          endtask
 000008   function void classify(realtime t[$], string s[$]);
 000008     int bits[$], used = -1, nafter; realtime mid, t_last, idle_start, idle;
 000008     iq body;
~000003     if (s.size() == 2 && s[0] == "+" && s[1] == "0") begin
%000000       real w = t[1] - t[0];
~000005       if (!(w >= 0.8 * T && w <= 1.3 * T)) errors.push_back($sformatf("link pulse %0.0f ns wide", w));
%000000       pstart.push_back(t[0]); pwidth.push_back(w);
%000000       return;
            end
 000008     mid = t[0] + T / 2;
 001712     forever begin
 001712       int found = -1;
 001712       for (int k = used + 1; k < s.size() - 1; k++) begin
~002575         if (k == 0) continue;
~000863         if (t[k] - mid <= T / 4 && mid - t[k] <= T / 4) begin found = k; break; end
              end
~001712       if (found < 0) break;
 001712       used = found;
 001712       bits.push_back(s[found] == "+");
 001712       mid = t[found] + T;
            end
 000008     t_last = (used >= 0) ? t[used] : t[0];
 000008     nafter = s.size() - 2 - (used < 0 ? 0 : used);       // transitions after the last bit, excluding the final "0"
~000003     if (nafter > 1 || (nafter == 1 && (s[used + 1] != "+" || (t[used + 1] - (t_last + T / 2) > T / 4) || ((t_last + T / 2) - t[used + 1] > T / 4)))) begin
%000000       errors.push_back("transitions after the last bit"); return;
            end
 000008     idle_start = (nafter == 1) ? t[used + 1] : t_last;
~000003     if (bits.size() > 0 && bits[$] == 0 && nafter == 0) begin errors.push_back("frame ends low, no TP_IDL"); return; end
 000008     idle = t[$] - idle_start;
 000008     idle_ns.push_back(idle);
~000003     if (!(idle >= 2.5 * T && idle <= 4.5 * T)) errors.push_back($sformatf("TP_IDL %0.0f ns", idle));
~000003     if (bits.size() < 64) begin errors.push_back("bad preamble or start frame delimiter (short)"); return; end
~000168     for (int k = 0; k < 56; k++) if (bits[k] != ((k % 2) == 0)) begin errors.push_back("bad preamble"); return; end
~000003     if (bits[56:63] != '{1, 0, 1, 0, 1, 0, 1, 1}) begin errors.push_back("bad start frame delimiter"); return; end
~000003     if ((bits.size() - 64) % 8) errors.push_back("bits after the last whole byte");
 001520     for (int i = 64; i + 8 <= bits.size(); i += 8) begin int v = 0; for (int j = 0; j < 8; j++) v |= bits[i + j] << j; body.push_back(v); end
~000003     if (nfr < 8) begin frames[nfr] = body; nfr++; end
          endfunction
        endclass
        
 000007 task automatic eth_send(int p, int n, iq data, real bit_ns = 100.0, real idle_ns = 300.0);
 000007   realtime t0 = $realtime / 1ns; real t = 0, half = bit_ns / 2;
~004168   foreach (data[i]) for (int k = 0; k < 8; k++) begin
 004168     int b = (data[i] >> k) & 1;
 004168     bv.drive(p, !b); bv.drive(n, b);  t += half; wait_ns(t0 + t - $realtime / 1ns);
 004168     bv.drive(p, b);  bv.drive(n, !b); t += half; wait_ns(t0 + t - $realtime / 1ns);
          end
 000007   bv.drive(p, 1); bv.drive(n, 0); t += idle_ns; wait_ns(t0 + t - $realtime / 1ns);
 000007   bv.drive(p, 0); bv.drive(n, 0);
        endtask
        
