//      // verilator_coverage annotation
        /*
         * Copyright (c) 2026 The PEMU team
         * SPDX-License-Identifier: Apache-2.0
         */
        
        `default_nettype none
        
        // One PEMU protocol engine. See docs/02_instruction_set.pdf for the instruction set.
        // Executes one instruction per tick (tick = every clkdiv+1 clocks).
        module pemu_engine #(
            parameter FIFO_DEPTH     = 4,   // words in each of the TX and RX FIFOs
            parameter HAS_PBUF       = 1,   // 0: MEM instructions are NOPs and the buffer port is idle
            parameter HAS_LINE_CODER = 1,   // 0: no NRZI, Manchester, bit stuffing or differential pair
            parameter HAS_CRC        = 1    // 0: no CRC unit, CRC reads return 0
        ) (
 158605     input  wire        clk,
~000082     input  wire        rst_n,
        
            // control from the host
 002518     input  wire        enable,
 000525     input  wire        restart,
 000514     input  wire        fifo_clear,
        
            // configuration
~000081     input  wire [15:0] clkdiv,
 000021     input  wire [3:0]  clkfrac,      // fractional divider: average tick period = CLKDIV + 1 + CLKFRAC/16 clocks
 000090     input  wire [5:0]  wrap_top,
~000055     input  wire [5:0]  wrap_bot,
 000056     input  wire [5:0]  start_pc,
 000069     input  wire [3:0]  out_base,
 000054     input  wire [4:0]  out_count,
 000062     input  wire [3:0]  set_base,
 000063     input  wire [2:0]  set_count,
 000057     input  wire [3:0]  side_base,
 000048     input  wire [1:0]  side_count,
 000047     input  wire        side_dir,     // 1: side-set drives pin directions (open-drain clocks)
 000065     input  wire [3:0]  in_base,
 000056     input  wire [3:0]  jmp_pin,
 000076     input  wire [13:0] shiftcfg,
 000052     input  wire [31:0] poly,
 000059     input  wire [15:0] own,          // owned pins: they become outputs on restart
 000060     input  wire        ev_en,        // pin-event vector: when pin ev_pin changes to level ev_pol,
 000058     input  wire        ev_pol,       //   the engine jumps to ev_pc from any state (waits, delays,
 000063     input  wire [3:0]  ev_pin,       //   stalls), dropping partial ISR bits; registers, OSR and
 000064     input  wire [5:0]  ev_pc,        //   FIFOs are kept; one-shot, re-armed by SET EVENT, 1
            // line coder (SETCFG[15:7])
 000069     input  wire [1:0]  tx_mode,      // 0 off (OUT PINS writes pins), 1 serial, 2 NRZI, 3 Manchester
 000063     input  wire        tx_diff,      // also drive pin OUT_BASE+1 with the complement
 000061     input  wire [2:0]  stuff_n,      // 0 off, else bit stuffing after N bits (TX) / destuffing (RX)
 000046     input  wire        stuff_any,    // 1: N equal bits (CAN rule), 0: N ones (USB rule)
 000066     input  wire        rx_sync,      // re-align the divider to mid-bit on transitions of IN_BASE
 000067     input  wire        rx_code,      // IN PINS reads the RX deserializer
 000051     input  wire        rx_nrzi,      // NRZI-decode received bits (also implied by tx_mode = 2)
        
            // program memory (synchronous read: instr is the word at the fetch_pc of the previous clock)
 009876     output wire [5:0]  fetch_pc,
 027569     output wire        fetch_en,     // the PC can change at the next edge: read the program memory
 008806     input  wire [15:0] instr,
 009286     output wire [5:0]  dbg_pc,
        
            // pins
 010634     input  wire [15:0] pins_in,
 000418     output wire [15:0] pins_out,
 000360     output reg  [15:0] pins_dir,
        
            // shared IRQ flags
 000862     input  wire [7:0]  irq_in,
 000050     output reg  [7:0]  irq_set,
 000043     output reg  [7:0]  irq_clr,
        
            // host side of the FIFOs
 012501     input  wire        tx_push,
 009893     input  wire [15:0] tx_wdata,
 000944     output wire        tx_full,
 012877     input  wire        rx_pop,
 000490     output wire [15:0] rx_rdata,
 001364     output wire        rx_empty,
        
            // packet buffer: the program memory of the partner engine, lent while that engine is stopped
 000526     output wire [5:0]  buf_addr,     // word address (the pointer)
 000627     output wire        buf_we,       // MEM WRITE completes this clock
 000954     output wire [15:0] buf_wdata,
 000088     output reg         buf_act,      // a MEM instruction ran since restart: ask for the partner's memory
 001648     output wire        buf_rd,       // the pointer moved: the lent memory must read the new word
 002308     input  wire        buf_ok,       // the partner's memory takes buf_addr / buf_we this clock
 002300     input  wire        buf_rvalid,   // buf_q (the top level's capture of the partner's memory output) is
                                             //   the word at buf_addr if the pointer has not moved for two clocks
 000442     input  wire [15:0] buf_q,
        
            // debug / status
 001015     output wire [15:0] dbg_x,
 002329     output wire [31:0] dbg_crc,
 003144     output wire        stalled,
 006168     output wire        dly_pending
        );
        
          // optional units: a unit left out sees a constant configuration and is pruned by synthesis
~000082   wire [1:0]  tx_mode_e = (HAS_LINE_CODER || (tx_mode == 2'd0)) ? tx_mode : 2'd1;
~000082   wire [2:0]  stuff_n_e = HAS_LINE_CODER ? stuff_n : 3'd0;
~000082   wire        rx_nrzi_e = HAS_LINE_CODER ? rx_nrzi : 1'b0;
~000082   wire        tx_diff_e = HAS_LINE_CODER ? tx_diff : 1'b0;
~000082   wire [31:0] poly_e    = HAS_CRC ? poly : 32'd0;
        
          // ------------------------------------------------------------------
          // opcodes and fields
          // ------------------------------------------------------------------
          localparam OP_JMP  = 4'd0;
          localparam OP_WAIT = 4'd1;
          localparam OP_IN   = 4'd2;
          localparam OP_OUT  = 4'd3;
          localparam OP_PP   = 4'd4;
          localparam OP_MOV  = 4'd5;
          localparam OP_IRQ  = 4'd6;
          localparam OP_SET  = 4'd7;
          localparam OP_LDI  = 4'd8;
          localparam OP_MARK = 4'd9;
          localparam OP_MEM  = 4'd11;
        
 000073   wire       out_right  = shiftcfg[0];
 000076   wire       in_right   = shiftcfg[1];
 000074   wire       autopull   = shiftcfg[2];
 000059   wire       autopush   = shiftcfg[3];
 000390   wire [4:0] pull_th    = (shiftcfg[7:4] == 4'd0) ? 5'd16 : {1'b0, shiftcfg[7:4]};
 000372   wire [4:0] push_th    = (shiftcfg[11:8] == 4'd0) ? 5'd16 : {1'b0, shiftcfg[11:8]};
 000056   wire       crc_on_out = HAS_CRC && shiftcfg[12];
 000047   wire       crc_on_in  = HAS_CRC && shiftcfg[13];
        
 008506   wire [3:0] op   = instr[15:12];
 006502   wire [2:0] ds   = instr[11:9];
 008806   wire [8:0] arg  = instr[8:0];
 008837   wire [4:0] nbit = {1'b0, arg[3:0]} + 5'd1;   // 1..16 for IN / OUT
          // nbit ones (bit k set when arg[3:0] >= k): decoded from the field, no adder in front
~008051   reg  [15:0] nmask;
          integer     nk;
 001312   always @* for (nk = 0; nk < 16; nk = nk + 1) nmask[nk] = (arg[3:0] >= nk);
        
          // ------------------------------------------------------------------
          // state
          // ------------------------------------------------------------------
 009286   reg [5:0]  pc;
 001015   reg [15:0] x;
 000712   reg [15:0] y;
 000273   reg [15:0] osr;
 000465   reg [4:0]  osr_cnt;
 000954   reg [15:0] isr;
 000887   reg [4:0]  isr_cnt;
 009902   reg [2:0]  dly;
~047068   reg [16:0] div_cnt;              // 17 bits: a stretched period of the largest divider still fits
 001985   reg [3:0]  fracc;                // fractional divider accumulator
 001234   reg        stretch;              // this tick period is one clock longer
 000083   reg        coder_own;            // the line coder drives its pins (until a raw pin write)
~071291   reg [15:0] timer;
 002329   reg [31:0] crc;
 001384   reg [15:0] crc_buf;
 005418   reg [4:0]  crc_n;
 005666   reg [15:0] last_pins;
 000100   reg        irq_waiting;
 003144   reg        stall_q;
 010739   reg        ev_last;              // event pin level at the previous clock
 000370   reg        ev_arm;               // event vector armed (one-shot)
 000311   reg [15:0] pins_out_r;           // pin values written by instructions and side-set
 000526   reg [5:0]  bptr;                 // packet buffer pointer
 001648   reg        bmoved;               // the pointer changed at the last clock edge: buf_q is not yet its word
 001646   reg        bmoved2;              // ... or at the edge before (the top level captures the word one clock later)
          // TX line coder: serializer
 000238   reg [15:0] cbuf;                 // bits waiting, next bit in bit 0
 000635   reg [4:0]  ccnt;
 000319   reg        cur;                  // bit being sent (Manchester)
 000110   reg        mact;                 // a coded bit period is in progress
 000425   reg        line;                 // line level (NRZI state / idle level)
 000456   reg [2:0]  trun;                 // run length of equal transmitted bits
 000326   reg        tlast;
 000559   reg        coder_lvl;            // registered coder output
 000226   reg        line_pend;            // a raw pin write just set the line: its level is pins_out_r[ob_q]
 000010   reg  [3:0] ob_q;                 // OUT_BASE of that raw write (OUT_BASE may change in the next clock)
          // RX line coder: deserializer
 000809   reg [15:0] rbuf;                 // received bits, first in bit 0
 005993   reg [4:0]  rcnt;
 003723   reg        rprev;                // previous sample (NRZI decode)
 005948   reg [2:0]  rrun;
 004172   reg        rlast;
 010785   reg        rx_lvl;               // IN_BASE level at the previous clock (clock recovery)
        
          assign dbg_pc      = pc;
          assign dbg_x       = x;
          assign dbg_crc     = crc;
          assign stalled     = stall_q;
          assign dly_pending = (dly != 3'd0);
        
 001227   wire crc_busy = (crc_n != 5'd0);
        
          // ------------------------------------------------------------------
          // FIFOs
          // ------------------------------------------------------------------
 000409   wire [15:0] tx_head;
 000594   wire        tx_empty;
 000032   wire        rx_full;
 000889   reg         tx_pop_eng;
 001449   reg         rx_push_eng;
 000553   reg  [15:0] rx_wdata_eng;
        
          pemu_fifo #(.DEPTH(FIFO_DEPTH)) u_txf (
              .clk(clk), .rst_n(rst_n), .clear(fifo_clear),
              .push(tx_push), .din(tx_wdata),
              .pop(tx_pop_eng), .dout(tx_head),
              .full(tx_full), .empty(tx_empty)
          );
        
          pemu_fifo #(.DEPTH(FIFO_DEPTH)) u_rxf (
              .clk(clk), .rst_n(rst_n), .clear(fifo_clear),
              .push(rx_push_eng), .din(rx_wdata_eng),
              .pop(rx_pop), .dout(rx_rdata),
              .full(rx_full), .empty(rx_empty)
          );
        
          // ------------------------------------------------------------------
          // helpers
          // ------------------------------------------------------------------
 196726   function [15:0] rev16;
            input [15:0] v;
 196726     integer k;
 196726     begin
 3147616       for (k = 0; k < 16; k = k + 1) rev16[k] = v[15-k];
            end
          endfunction
        
          // n ones from bit 0 up (all ones for n >= 16), as a thermometer code: bit k is (n > k).
          // Sixteen small comparators instead of a shifter and a subtractor.
 114636   function [15:0] lowmask;
            input [4:0] n;
 114636     integer k;
 114636     begin
 1834176       for (k = 0; k < 16; k = k + 1) lowmask[k] = (n > k);
            end
          endfunction
        
          // rotate left: the upper half of {v, v} shifted left (no 16 - s subtractor)
 229272   function [15:0] rotl16;
            input [15:0] v;
            input [3:0]  s;
 229272     reg   [31:0] d;
 229272     begin
 229272       d      = {v, v} << s;
 229272       rotl16 = d[31:16];
            end
          endfunction
        
          // write the low n bits of val into vec starting at position base (wrapping):
          // rotate the value and a mask of n ones by base, then merge
 114636   function [15:0] put_bits;
            input [15:0] vec;
            input [15:0] val;
            input [3:0]  base;
            input [4:0]  n;
 114636     reg   [15:0] m;
 114636     begin
 114636       m        = rotl16(lowmask(n), base);
 114636       put_bits = (vec & ~m) | (rotl16(val, base) & m);
            end
          endfunction
        
          // pins rotated so that bit 0 is pin in_base
 010634   wire [31:0] pins_dbl = {pins_in, pins_in};
 010785   wire [15:0] pins_rot = pins_dbl[{1'b0, in_base} +: 16];
        
        `ifdef BUG_NO_PULL_JUSTIFY
          wire [15:0] pull_word = tx_head;                                       // planted bug: no justification
        `else
 104271   wire [15:0] pull_word = out_right ? tx_head : (tx_head << (5'd16 - pull_th));
        `endif
        
          // ------------------------------------------------------------------
          // tick generation
          // ------------------------------------------------------------------
~001311   wire [16:0] tgt   = {1'b0, clkdiv} + {16'd0, stretch};   // last count of this tick period
 027188   wire tick  = enable && (div_cnt == tgt);
 002001   wire [4:0]  frac_sum  = {1'b0, fracc} + {1'b0, clkfrac};
 158519   wire        stretch_n = restart ? 1'b0 : (tick ? frac_sum[4] : stretch);
        `ifdef BUG_EVENT_LEVEL
          wire ev_fire = enable && ev_en && ev_arm && (pins_in[ev_pin] == ev_pol);         // planted bug: level, not edge
        `else
 000269   wire ev_fire = enable && ev_en && ev_arm && (pins_in[ev_pin] == ev_pol) && (ev_last != ev_pol);
        `endif
 024795   wire exec  = tick && (dly == 3'd0) && !restart && !ev_fire;
        
          // ---------------- line coder (combinational part) ----------------
 000076   wire        tx_on     = (tx_mode_e != 2'd0);
        `ifdef BUG_STUFF_LATE
          wire        stuff_due = (stuff_n_e != 3'd0) && (trun == stuff_n_e + 3'd1) && (stuff_any || tlast);   // planted bug
        `else
 000044   wire        stuff_due = (stuff_n_e != 3'd0) && (trun == stuff_n_e) && (stuff_any || tlast);
        `endif
 001265   wire        tx_emit   = tick && tx_on && !restart && !ev_fire && ((ccnt != 5'd0) || stuff_due);
 001108   wire        tx_pop    = tx_emit && !stuff_due;
 111442   wire        tx_bit    = stuff_due ? ~tlast : cbuf[0];
 000628   wire [4:0]  c_base    = ccnt - {4'd0, tx_pop};
 262584   wire [15:0] b_base    = tx_pop ? (cbuf >> 1) : cbuf;
        
 010785   wire        rx_s      = pins_in[in_base];
 000046   wire        manch_rx  = (tx_mode_e == 2'd3);
 091414   wire        rx_d      = manch_rx ? rx_s :                                // Manchester: the level after the mid-bit edge
 044593                           (((tx_mode_e == 2'd2) || rx_nrzi_e) ? (rx_s == rprev) : rx_s);   // NRZI: no change = 1
 001170   wire        r_stuff   = !manch_rx && (stuff_n_e != 3'd0) && (rrun == stuff_n_e) && (stuff_any || rlast);
          // Clock recovery. NRZ / NRZI: every edge of IN_BASE re-phases the divider to mid-bit, and the
          // bit is sampled at the next tick.
          // Manchester (TX_MODE = 3): only mid-bit edges count, and each one delivers its bit at once (the
          // new level is the bit value), so no sample point has to be placed inside a 2-clock half bit.
          // The divider restarts at every accepted edge; an edge is accepted once 3/4 of a bit has passed
          // (a boundary edge comes after 1/2), or after a whole bit without one, or when it starts a packet.
          // rrun (the de-stuffing run counter, unused in Manchester) counts bit times without an edge:
          // at 2 the frame has ended, and the deserializer fills its last word with zeros (see below).
          // divider value at about 3/4 bit: CLKDIV - CLKDIV/4, a shift and one subtractor (the exact
          // CLKDIV - (CLKDIV+1)/4 needs an incrementer as well and decodes the same from 5 clocks per bit up)
~000052   wire [16:0] rx_win    = {1'b0, clkdiv} - {3'd0, clkdiv[15:2]};
        `ifdef BUG_MANCH_RX_NO_WINDOW
          wire        rx_mid    = 1'b1;                                            // planted bug: boundary edges count too
        `else
 009255   wire        rx_mid    = !manch_rx || ev_fire || (rrun != 3'd0) || (div_cnt >= rx_win);
        `endif
 011731   wire        rx_resync = rx_sync && (rx_s != rx_lvl) && rx_mid;
~000392   wire [16:0] rx_reload = manch_rx ? 17'd0 : {2'b0, clkdiv[15:1]};       // Manchester: restart at the edge
 145216   wire        rx_sample = manch_rx ? (rx_resync && rx_code && !restart)
 145216                                    : (tick && rx_code && !restart && !ev_fire);
 000311   wire        rx_lost   = manch_rx && rx_code && (rrun >= 3'd2);           // two bit times without a mid-bit edge
        
          // side-set and delay split of the DS field
 004416   wire [2:0] side_val  = ds >> (3 - side_count);
 000119   wire [2:0] dly_mask  = 3'b111 >> side_count;
 004957   wire [2:0] dly_field = ds & dly_mask;
        
          // ------------------------------------------------------------------
          // CRC step (1 bit per clock, reflected form)
          // ------------------------------------------------------------------
          // CRC width follows the polynomial: in reflected form the top set bit of POLY is
          // bit (width - 1), so smearing it to the right gives the mask of used CRC bits.
          // crc_mask[i] = OR of poly_e[31:i], built as a chain (31 two-input ORs; POLY is configuration,
          // so the chain's depth does not matter).
~000048   wire [31:0] crc_mask;
          assign crc_mask[31] = poly_e[31];
          genvar gm;
          generate
            for (gm = 0; gm < 31; gm = gm + 1) begin : g_crc_mask
              assign crc_mask[gm] = crc_mask[gm + 1] | poly_e[gm];
            end
          endgenerate
 002418   wire [31:0] crc_step = ((crc >> 1) ^ (((crc[0] ^ crc_buf[0]) != 1'b0) ? poly_e : 32'd0)) & crc_mask;
        
          // ------------------------------------------------------------------
          // execute (combinational)
          // ------------------------------------------------------------------
 014772   reg        done;
 010625   reg [5:0]  nx_pc;
 001051   reg [15:0] nx_x, nx_y, nx_osr, nx_isr;
 000908   reg [4:0]  nx_osr_cnt, nx_isr_cnt;
 000389   reg [15:0] nx_pout, nx_pdir, side_pdir;
 002329   reg [31:0] nx_crc;
 001264   reg        crc_load;
 000397   reg [15:0] crc_load_bits;
 000688   reg [4:0]  crc_load_n;
 000276   reg        mark;
 000107   reg        nx_irq_waiting;
        
          // scratch values
 015199   reg [15:0] src_v;
 006620   reg [15:0] val;
 000359   reg [15:0] osr_s;
 000790   reg [4:0]  cnt_s;
 005693   reg [4:0]  cnt_sum;
 003564   reg [15:0] isr_s;
 002209   reg        need_crc;
 003626   reg        cond;
 001307   reg [3:0]  wpin;
 001329   reg [2:0]  mov_dst;
          // one shared pin-write unit for OUT / MOV / SET to pins or pin directions
 006462   reg [15:0] side_res;
          // shared shift datapath (OUT and IN never execute in the same tick)
 000445   reg [15:0] osr_in;               // OSR after an autopull refill (OUT)
 009375   reg [15:0] in_val;               // IN source bits, masked to n
~002064   reg [31:0] shl32;                // {16'b0, OSR or ISR} << n
~005810   reg [31:0] shr32;                // {0, OSR} or {IN bits, ISR} >> n
 001859   reg [15:0] wire_bits;            // OUT bits in the order they leave (CRC feed, serializer)
 000512   reg [15:0] push_raw;             // word to push, before right-justification
 000754   reg [4:0]  push_cnt;
          // line coder requests from the instruction being executed
 000133   reg        tx_app;               // OUT PINS appends bits to the serializer
 000051   reg [15:0] tx_app_bits;
 000058   reg [4:0]  tx_app_n;
 000234   reg        tx_raw;               // SET / MOV PINS wrote the coder pin directly
 001212   reg        rx_take;              // IN PINS takes bits from the deserializer
 001151   reg [4:0]  rx_take_n;
 000449   reg        ev_arm_wr;            // SET EVENT
 000204   reg        ev_arm_val;
 001491   reg        pw_en;
 000481   reg        pw_dir;
 000643   reg [15:0] pw_val;
 000852   reg [3:0]  pw_base;
 001005   reg [4:0]  pw_n;
        
 300206   always @* begin
 300206     done           = 1'b0;
        `ifdef BUG_WRAP_IGNORED
            nx_pc          = pc + 6'd1;                                          // planted bug: no wrap
        `else
 300206     nx_pc          = (pc == wrap_top) ? wrap_bot : pc + 6'd1;
        `endif
 300206     nx_x           = x;
 300206     nx_y           = y;
 300206     nx_osr         = osr;
 300206     nx_osr_cnt     = osr_cnt;
 300206     nx_isr         = isr;
 300206     nx_isr_cnt     = isr_cnt;
 300206     nx_pout        = pins_out_r;
 300206     nx_pdir        = pins_dir;
 300206     side_pdir      = pins_dir;
 300206     nx_crc         = crc;
 300206     crc_load       = 1'b0;
 300206     crc_load_bits  = 16'd0;
 300206     crc_load_n     = 5'd0;
 300206     mark           = 1'b0;
 300206     nx_irq_waiting = irq_waiting;
 300206     side_res       = 16'd0;
 300206     tx_app         = 1'b0;
 300206     tx_app_bits    = 16'd0;
 300206     tx_app_n       = 5'd0;
 300206     tx_raw         = 1'b0;
 300206     rx_take        = 1'b0;
 300206     rx_take_n      = 5'd0;
 300206     ev_arm_wr      = 1'b0;
 300206     ev_arm_val     = 1'b0;
 300206     pw_en          = 1'b0;
 300206     pw_dir         = 1'b0;
 300206     pw_val         = 16'd0;
 300206     pw_base        = 4'd0;
 300206     pw_n           = 5'd0;
 300206     irq_set        = 8'd0;
 300206     irq_clr        = 8'd0;
 300206     tx_pop_eng     = 1'b0;
 300206     rx_push_eng    = 1'b0;
 300206     rx_wdata_eng   = 16'd0;
 300206     src_v          = 16'd0;
 300206     val            = 16'd0;
 300206     osr_s          = osr;
 300206     cnt_s          = osr_cnt;
 300206     cnt_sum        = 5'd0;
 300206     isr_s          = isr;
 300206     need_crc       = 1'b0;
 300206     cond           = 1'b0;
 300206     wpin           = 4'd0;
 300206     mov_dst        = 3'd0;
        
            // common source selector for IN and MOV
 300206     case ((op == OP_MOV) ? arg[2:0] : arg[8:6])
 118361       3'd0: src_v = pins_rot;
 028752       3'd1: src_v = x;
 036503       3'd2: src_v = y;
 027633       3'd3: src_v = 16'd0;
 022014       3'd4: src_v = timer;
 024039       3'd5: src_v = crc[15:0];
 018739       3'd6: src_v = isr;
 024165       3'd7: src_v = osr;
            endcase
        
            // ---- shared datapath, computed once for the current instruction ----
 300206     osr_in    = (autopull && (osr_cnt >= pull_th)) ? pull_word : osr;
 300206     in_val    = ((rx_code && (arg[8:6] == 3'd0)) ? rbuf : src_v) & nmask;
            // shift by nbit = arg + 1 as a fixed 1-bit shift then a shift by arg: the shifter's
            // select lines come straight from the instruction field, not through an adder
 300206     shl32     = {15'd0, (op == OP_OUT) ? osr_in : isr, 1'b0} << arg[3:0];
 300206     shr32     = {1'b0, ((op == OP_OUT) ? {16'd0, osr_in} : {in_val, isr}) >> 1} >> arg[3:0];
 300206     wire_bits = out_right ? (osr_in & nmask) : (rev16(osr_in) & nmask);
 300206     push_raw  = 16'd0;
 300206     push_cnt  = 5'd0;
        
 188196     if (exec) begin
              // side-set is applied every time the instruction is tried
 112010       side_res = put_bits(side_dir ? pins_dir : pins_out_r, {13'd0, side_val}, side_base, {3'd0, side_count});
 079195       if (side_dir) side_pdir = side_res;
 079195       else          nx_pout   = side_res;
 112010       nx_pdir = side_pdir;
        
 112010       case (op)
                // ------------------------------------------------------------
 011787         OP_JMP: begin
 011787           done = 1'b1;
 011787           case (arg[8:6])
 004954             3'd0: cond = 1'b1;
 000703             3'd1: cond = (x == 16'd0);
        `ifdef BUG_XDEC_BEFORE_TEST
                    3'd2: begin cond = (x != 16'd1); nx_x = x - 16'd1; end   // planted bug: tests the decremented value
        `else
 000520             3'd2: begin cond = (x != 16'd0); nx_x = x - 16'd1; end
        `endif
 001696             3'd3: cond = (y == 16'd0);
 001875             3'd4: begin cond = (y != 16'd0); nx_y = y - 16'd1; end
 000457             3'd5: cond = (x != y);
 000366             3'd6: cond = pins_in[jmp_pin];
        `ifdef BUG_OSRE_COND
                    3'd7: cond = (osr_cnt <= pull_th);                          // planted bug: off by one
        `else
 001216             3'd7: cond = (osr_cnt < pull_th);
        `endif
                  endcase
 010190           if (cond) nx_pc = arg[5:0];
                end
        
                // ------------------------------------------------------------
 021043         OP_WAIT: begin
 021043           case (arg[7:6])
 002940             2'd0: begin
 002940               wpin = arg[3:0];
 002940               done = (pins_in[wpin] == arg[8]);
                    end
 003878             2'd1: begin
 003878               wpin = in_base + arg[3:0];
 003878               done = (pins_in[wpin] == arg[8]);
                    end
 007322             2'd2: begin
 007322               done = (irq_in[arg[2:0]] == arg[8]);
        `ifndef BUG_IRQ_WAIT_NO_CLEAR
 007150               if (done && arg[8]) irq_clr[arg[2:0]] = 1'b1;
        `endif
                    end
 006903             2'd3: begin
 006903               wpin = in_base + arg[3:0];
        `ifdef BUG_EDGE_AS_LEVEL
                      done = (pins_in[wpin] == arg[8]);                         // planted bug: level, not edge
        `else
 006903               done = (last_pins[wpin] != arg[8]) && (pins_in[wpin] == arg[8]);
        `endif
                    end
                  endcase
                end
        
                // ------------------------------------------------------------
 033715         OP_IN: begin
 033715           val = in_val;                                         // pins / X / Y / ... or decoded line bits
 030951           if (in_right) isr_s = shr32[15:0];                    // (isr >> n) | (val << (16 - n))
 002764           else          isr_s = shl32[15:0] | val;              // (isr << n) | val
 033715           cnt_sum = (({1'b0, isr_cnt} + {1'b0, nbit}) > 6'd16) ? 5'd16 : isr_cnt + nbit;
 033715           need_crc = crc_on_in || (arg[8:6] == 3'd5);
 002432           if (need_crc && crc_busy) begin
 002432             done = 1'b0;
 023910           end else if (rx_code && (arg[8:6] == 3'd0) && (rcnt < nbit)) begin
 023910             done = 1'b0;                              // wait for enough decoded bits
        `ifndef BUG_AUTOPUSH_NO_STALL
 006982           end else if (autopush && (cnt_sum >= push_th) && rx_full) begin
 000391             done = 1'b0;
        `endif
 006982           end else begin
 006982             done = 1'b1;
 003925             if (rx_code && (arg[8:6] == 3'd0)) begin
 003925               rx_take   = 1'b1;
 003925               rx_take_n = nbit;
                    end
 005377             if (crc_on_in) begin
 001605               crc_load      = 1'b1;
 001605               crc_load_bits = val;
 001605               crc_load_n    = nbit;
                    end
 005986             if (autopush && (cnt_sum >= push_th)) begin
 000996               rx_push_eng  = 1'b1;
 000996               push_raw     = isr_s;
 000996               push_cnt     = cnt_sum;
 000996               nx_isr       = 16'd0;
 000996               nx_isr_cnt   = 5'd0;
 005986             end else begin
 005986               nx_isr     = isr_s;
 005986               nx_isr_cnt = cnt_sum;
                    end
                  end
                end
        
                // ------------------------------------------------------------
 005854         OP_OUT: begin
 003155           if (autopull && (osr_cnt >= pull_th)) cnt_s = 5'd0;
 003289           if (out_right) begin
 003289             val   = osr_in & nmask;
 003289             osr_s = shr32[15:0];                                // osr >> n
 002565           end else begin
 002565             val   = shl32[31:16];                               // osr >> (16 - n)
 002565             osr_s = shl32[15:0];                                // osr << n
                  end
 005854           cnt_sum  = (({1'b0, cnt_s} + {1'b0, nbit}) > 6'd16) ? 5'd16 : cnt_s + nbit;
 005854           need_crc = crc_on_out || (arg[8:6] == 3'd7);
 001116           if (autopull && (osr_cnt >= pull_th) && tx_empty) begin
 001116             done = 1'b0;
 001436           end else if (need_crc && crc_busy) begin
 001436             done = 1'b0;
 003006           end else if (tx_on && (arg[8:6] == 3'd0) && (({1'b0, c_base} + {1'b0, nbit}) > 6'd16)) begin
 000296             done = 1'b0;                              // serializer full
 003006           end else begin
 003006             done = 1'b1;
 002044             if (autopull && (osr_cnt >= pull_th)) tx_pop_eng = 1'b1;
 003006             nx_osr     = osr_s;
 003006             nx_osr_cnt = cnt_sum;
 001906             if (need_crc) begin
 001100               crc_load      = 1'b1;
        `ifdef BUG_CRC_MSB_ORDER
                      crc_load_bits = val;                                       // planted bug: wrong bit order for MSB-first
        `else
 001100               crc_load_bits = wire_bits;
        `endif
 001100               crc_load_n    = nbit;
                    end
 003006             case (arg[8:6])
 000561               3'd0: begin
 000335                 if (tx_on) begin                      // bits go to the line coder, in wire order
 000226                   tx_app      = 1'b1;
 000226                   tx_app_bits = wire_bits;
 000226                   tx_app_n    = nbit;
 000335                 end else begin
 000335                   pw_en = 1'b1; pw_val = val; pw_base = out_base; pw_n = nbit;
                        end
                      end
 000408               3'd1: nx_x = val;
 000458               3'd2: nx_y = val;
 000361               3'd4: begin pw_en = 1'b1; pw_dir = 1'b1; pw_val = val; pw_base = out_base; pw_n = nbit; end
 000339               3'd5: nx_pc = val[5:0];
 000255               3'd6: begin nx_isr = val; nx_isr_cnt = nbit; end
 000624               default: ;
                    endcase
                  end
                end
        
                // ------------------------------------------------------------
 005787         OP_PP: begin
 003745           if (!arg[8]) begin
                    // PUSH
 000608             if (arg[7] && (isr_cnt < push_th)) begin
 000608               done = 1'b1;
 002708             end else if (rx_full) begin
 000429               done = !arg[6];
 000321               if (done) begin
 000108                 nx_isr     = 16'd0;
 000108                 nx_isr_cnt = 5'd0;
                      end
 002708             end else begin
 002708               done         = 1'b1;
 002708               rx_push_eng  = 1'b1;
 002708               push_raw     = isr;
 002708               push_cnt     = isr_cnt;
 002708               nx_isr       = 16'd0;
 002708               nx_isr_cnt   = 5'd0;
                    end
 002042           end else begin
                    // PULL
 000307             if (arg[7] && (osr_cnt < pull_th)) begin
 000307               done = 1'b1;
 000936             end else if (tx_empty) begin
 000936               done = !arg[6];
 000911               if (done) begin
 000025                 nx_osr     = x;           // filler from X; the OSR stays marked empty, so a program
 000025                 nx_osr_cnt = 5'd16;       // can tell an underrun (jmp !osre, pull ifempty)
                      end
 000799             end else begin
 000799               done       = 1'b1;
 000799               tx_pop_eng = 1'b1;
 000799               nx_osr     = pull_word;
 000799               nx_osr_cnt = 5'd0;
                    end
                  end
                end
        
                // ------------------------------------------------------------
 007480         OP_MOV: begin
 007480           case (arg[5:4])
 001121             2'd1:    val = ~src_v;
 001254             2'd3:    val = (arg[2:0] == 3'd6) ? {11'd0, isr_cnt} :          // %isr: bits in ISR
 001056                            (arg[2:0] == 3'd7) ? {11'd0, osr_cnt} : src_v;   // %osr: bits shifted out of OSR
 001315             2'd2:    val = rev16(src_v);
 003790             default: val = src_v;
                  endcase
 007480           mov_dst  = arg[8:6];
 007480           need_crc = (arg[2:0] == 3'd5) || (mov_dst == 3'd3);
 001477           if (need_crc && crc_busy) begin
 001477             done = 1'b0;
 005625           end else if (tx_on && (mov_dst == 3'd0) && ((ccnt != 5'd0) || stuff_due)) begin
 000378             done = 1'b0;                              // raw pin write waits for the coder to drain
 005625           end else begin
 005425             if (tx_on && (mov_dst == 3'd0)) tx_raw = 1'b1;
 005625             done = 1'b1;
 005625             case (mov_dst)
 000396               3'd0: begin pw_en = 1'b1; pw_val = val; pw_base = out_base; pw_n = out_count; end
 001613               3'd1: nx_x = val;
 000302               3'd2: nx_y = val;
 000405               3'd3: nx_crc = {((arg[5:4] == 2'd1) ? 16'hFFFF : 16'h0000), val} & crc_mask;
 000231               3'd4: begin pw_en = 1'b1; pw_dir = 1'b1; pw_val = val; pw_base = out_base; pw_n = out_count; end
 000715               3'd5: nx_pc = val[5:0];
 001703               3'd6: begin nx_isr = val; nx_isr_cnt = 5'd0; end
 000260               3'd7: begin nx_osr = val; nx_osr_cnt = 5'd0; end
                    endcase
                  end
                end
        
                // ------------------------------------------------------------
 007966         OP_IRQ: begin
 007966           case (arg[7:6])
 000427             2'd0: begin done = 1'b1; irq_set[arg[2:0]] = 1'b1; end
 000338             2'd1: begin done = 1'b1; irq_clr[arg[2:0]] = 1'b1; end
 006481             2'd2: begin
 000230               if (!irq_waiting) begin
 000230                 irq_set[arg[2:0]] = 1'b1;
 000230                 nx_irq_waiting    = 1'b1;
 006107               end else if (!irq_in[arg[2:0]]) begin
 000144                 done           = 1'b1;
 000144                 nx_irq_waiting = 1'b0;
                      end
                    end
 000720             default: done = 1'b1;
                  endcase
                end
        
                // ------------------------------------------------------------
 003998         OP_SET: begin
 003998           done = !(tx_on && (arg[8:6] == 3'd0) && ((ccnt != 5'd0) || stuff_due));   // raw write waits for the coder
 003998           case (arg[8:6])
 000969             3'd0: if (done) begin
 000825               pw_en = 1'b1; pw_val = {10'd0, arg[5:0]}; pw_base = set_base; pw_n = {2'd0, set_count};
 000825               tx_raw = tx_on;
                    end
 000272             3'd1: nx_x = {10'd0, arg[5:0]};
 000297             3'd2: nx_y = {10'd0, arg[5:0]};
 000969             3'd3: begin ev_arm_wr = 1'b1; ev_arm_val = arg[0]; end
 000478             3'd4: begin pw_en = 1'b1; pw_dir = 1'b1; pw_val = {10'd0, arg[5:0]}; pw_base = set_base; pw_n = {2'd0, set_count}; end
 001013             default: ;
                  endcase
                end
        
                // ------------------------------------------------------------
 002769         OP_LDI: begin
 002769           done = 1'b1;
 001558           if (arg[8]) nx_y = {8'd0, arg[7:0]};
 001211           else        nx_x = {8'd0, arg[7:0]};
                end
        
 000574         OP_MARK: begin
 000574           done = 1'b1;
 000574           mark = 1'b1;
                end
        
                // ------------------------------------------------------------
~009165         OP_MEM: if (!HAS_PBUF) done = 1'b1; else begin
 009165           case (arg[7:6])
 004190             2'd0: begin                                       // MEM READ: OSR = word at the pointer
        `ifdef BUG_MEM_READ_EARLY
                      done = buf_rvalid;                              // planted bug: ignores the memory's latency
        `else
 004190               done = buf_rvalid && !bmoved && !bmoved2;
        `endif
 002981               if (done) begin nx_osr = buf_q; nx_osr_cnt = 5'd0; end
                    end
 002748             2'd1: begin                                       // MEM WRITE: word at the pointer = ISR
 002748               done = buf_ok;
 001502               if (done) begin nx_isr = 16'd0; nx_isr_cnt = 5'd0; end
                    end
 001003             2'd2: done = 1'b1;                                // MEM SEEK n
 001224             default: begin done = 1'b1; nx_x = {10'd0, bptr}; end   // MEM TELL: X = pointer
                  endcase
                end
        
 001872         default: done = 1'b1;   // reserved opcodes act as NOP
              endcase
        
              // one shared right-justification shifter for autopush and PUSH
 108306       if (rx_push_eng) rx_wdata_eng = (in_right && (push_cnt != 5'd0)) ? (push_raw >> (5'd16 - push_cnt)) : push_raw;
        
              // the single shared pin-write unit (instruction writes win over side-set)
 109384       if (pw_en) begin
 001556         if (pw_dir) nx_pdir = put_bits(nx_pdir, pw_val, pw_base, pw_n);
 001556         else        nx_pout = put_bits(nx_pout, pw_val, pw_base, pw_n);
              end
            end
          end
        
          wire _unused_shr = &{shr32[31:16], 1'b0};    // only the low half of the right shift is used
        
          // Address for the synchronous program memory: the PC this engine will have after the
          // coming clock edge, so the memory output always holds the instruction at PC.
 298105   assign fetch_pc = restart ? start_pc : (ev_fire ? ev_pc : ((exec && done) ? nx_pc : pc));
          // The PC changes only on reset, restart, an event or a tick, so the memory only needs a read
          // then; in other cycles its output still holds the instruction at PC. These signals are early
          // in the cycle (no instruction decode), so the read enable adds no delay to the critical paths.
          assign fetch_en = !rst_n || restart || ev_fire || tick;
        
          // ------------------------------------------------------------------
          // next-state helpers for the divider and the line coder
          // ------------------------------------------------------------------
 014772   wire        do_ins = exec && done;                       // an instruction completes this clock
        
          // packet buffer outputs (the pointer registers are a gated group below)
 001722   wire        mem_ins = HAS_PBUF && do_ins && (op == OP_MEM);
          assign buf_addr  = bptr;
          assign buf_we    = mem_ins && (arg[7:6] == 2'd1);
          assign buf_wdata = isr;
          assign buf_rd    = bmoved;
        
~262180   wire [16:0] div_n = restart ? {1'b0, clkdiv} :
 238913                       (!enable ? div_cnt :
 204215                       (rx_resync ? rx_reload :             // clock recovery
 203690                       (ev_fire ? tgt :
 109082                       ((div_cnt == tgt) ? 17'd0 : div_cnt + 17'd1))));
        
          // serializer
 000133   wire        tx_append = do_ins && tx_app;
 299980   wire [15:0] cbuf_n    = tx_append ? (b_base | (tx_app_bits << c_base)) : b_base;
 299980   wire [4:0]  ccnt_n    = tx_append ? (c_base + tx_app_n) : c_base;
 299712   wire        mact_n    = (do_ins && tx_raw) ? 1'b0 : (tx_emit ? 1'b1 : ((tick && tx_on) ? 1'b0 : mact));
 262392   wire        cur_n     = tx_emit ? tx_bit : cur;
          // A raw write sets the line to the written pin level. Taking it from pins_out_r one clock
          // later (line_e) keeps the pin-write unit out of the line-coder flops (slow-corner setup path).
 102645   wire        line_e    = line_pend ? pins_out_r[ob_q] : line;
 102645   wire        lvl_e     = line_pend ? pins_out_r[ob_q] : coder_lvl;   // coder level as the model sees it (bench only)
 299712   wire        line_n    = (do_ins && tx_raw) ? line_e :
        `ifdef BUG_NRZI_INVERT
                                  (tx_emit ? ((tx_mode_e == 2'd2) ? (tx_bit ? ~line_e : line_e) : tx_bit) : line_e);   // planted bug: toggles on 1
        `else
 297490                           (tx_emit ? ((tx_mode_e == 2'd2) ? (tx_bit ? line_e : ~line_e) : tx_bit) : line_e);
        `endif
~001390   wire [16:0] tgt_n     = {1'b0, clkdiv} + {16'd0, stretch_n};
~001027   wire [16:0] half_at   = (tgt_n + 17'd1) >> 1;
 028181   wire        half_n    = (div_n >= half_at);
        `ifdef BUG_MANCH_PHASE
          wire        lvl_n     = ((tx_mode_e == 2'd3) && mact_n) ? (half_n ? ~cur_n : cur_n) : line_n;   // planted bug: halves swapped
        `else
 298073   wire        lvl_n     = ((tx_mode_e == 2'd3) && mact_n) ? (half_n ? cur_n : ~cur_n) : line_n;
        `endif
 110152   wire [2:0]  trun_inc  = (trun == 3'd7) ? 3'd7 : trun + 3'd1;
        
          // deserializer
 001212   wire        rx_takes  = do_ins && rx_take;
 296281   wire [15:0] r_base    = rx_takes ? (rbuf >> rx_take_n) : rbuf;
 296281   wire [4:0]  rc_base   = rx_takes ? (rcnt - rx_take_n) : rcnt;
        `ifdef BUG_DESTUFF_KEEP
          wire        r_app     = rx_sample && (rc_base < 5'd16);                    // planted bug: stuff bit kept
        `else
 010284   wire        r_app     = rx_sample && !r_stuff && (rc_base < 5'd16);
        `endif
 080591   wire [2:0]  rrun_inc  = (rrun == 3'd7) ? 3'd7 : rrun + 3'd1;
        
          // effective pin outputs: the coder owns OUT_BASE (and OUT_BASE+1 for a differential pair)
 000095   wire [15:0] cm0 = 16'd1 << out_base;
 000310   wire [15:0] cm1 = tx_diff_e ? (16'd1 << (out_base + 4'd1)) : 16'd0;
          // the coder owns its pins from its first bit until a raw pin write (so SET can make USB SE0 or J)
 129809   assign pins_out = (tx_on && coder_own) ? ((pins_out_r & ~(cm0 | cm1)) | (coder_lvl ? cm0 : cm1)) : pins_out_r;
        
          // ------------------------------------------------------------------
          // registers
          // ------------------------------------------------------------------
          // Clock gating (see pemu_cg.v): the registers are split into groups that each change only
          // under a known condition; each group's clock runs only in cycles where that condition holds.
          // PEMU_CG_ON(e) is 1 in the real design (the gate does the work) and e under CG_AS_ENABLE, where
          // the formal equivalence check proves the gated design equal to the ungated one.
        `ifdef CG_AS_ENABLE
          `define PEMU_CG_ON(e) (e)
        `else
          `define PEMU_CG_ON(e) 1'b1
        `endif
 027569   wire en_ins = !rst_n || restart || ev_fire || tick;                 // instruction registers
 002600   wire en_tmr = !rst_n || restart || enable;                          // timer, divider
 025609   wire en_crc = !rst_n || restart || tick || crc_load || crc_busy;    // CRC unit
 000453   wire en_txc = !rst_n || restart || ev_fire || tx_on || line_pend || (coder_lvl != line);   // TX coder
 000518   wire en_rxc = !rst_n || restart || ev_fire || rx_code;              // RX decoder
 001344   wire en_buf = !rst_n || (HAS_PBUF && (restart || bmoved || bmoved2 || (exec && (op == OP_MEM)))); // packet buffer pointer
 143360   wire gclk_ins, gclk_tmr, gclk_crc, gclk_txc, gclk_rxc, gclk_buf;
          pemu_cg u_cg_ins (.clk(clk), .en(en_ins), .gclk(gclk_ins));
          pemu_cg u_cg_tmr (.clk(clk), .en(en_tmr), .gclk(gclk_tmr));
          pemu_cg u_cg_crc (.clk(clk), .en(en_crc), .gclk(gclk_crc));
          pemu_cg u_cg_txc (.clk(clk), .en(en_txc), .gclk(gclk_txc));
          pemu_cg u_cg_rxc (.clk(clk), .en(en_rxc), .gclk(gclk_rxc));
          pemu_cg u_cg_buf (.clk(clk), .en(en_buf), .gclk(gclk_buf));
        
          // always clocked: four 1-bit flags
 158605   always @(posedge clk) begin
 000410     if (!rst_n) begin
 000410       ev_last   <= 1'b0;
 000410       ev_arm    <= 1'b0;
 000410       line_pend <= 1'b0;
 000410       rx_lvl    <= 1'b0;
 000526     end else if (restart) begin
 000526       ev_last   <= pins_in[ev_pin];
 000526       ev_arm    <= 1'b1;
 000526       line_pend <= 1'b0;
 000526       rx_lvl    <= rx_s;
 157403     end else if (ev_fire) begin
 000266       ev_last   <= pins_in[ev_pin];
        `ifndef BUG_EVENT_NO_ONESHOT
 000266       ev_arm    <= 1'b0;          // one-shot: the vector code re-arms with SET EVENT, 1
        `endif
 000266       line_pend <= 1'b0;
 000266       rx_lvl    <= rx_s;
 157403     end else begin
 157403       ev_last   <= pins_in[ev_pin];
 157403       rx_lvl    <= rx_s;
 157403       line_pend <= do_ins && tx_raw;
 157177       if (do_ins && tx_raw) ob_q <= out_base;
 156964       if (do_ins && ev_arm_wr) ev_arm <= ev_arm_val;
            end
          end
        
          // instruction registers: change only on reset, restart, an event or a tick
~064836   always @(posedge gclk_ins) if (`PEMU_CG_ON(en_ins)) begin
 000410     if (!rst_n) begin
 000410       pc          <= 6'd0;
 000410       x           <= 16'd0;
 000410       y           <= 16'd0;
 000410       osr         <= 16'd0;
 000410       osr_cnt     <= 5'd16;
 000410       isr         <= 16'd0;
 000410       isr_cnt     <= 5'd0;
 000410       dly         <= 3'd0;
 000410       last_pins   <= 16'd0;
 000410       irq_waiting <= 1'b0;
 000410       stall_q     <= 1'b0;
 000410       pins_out_r  <= 16'd0;
 000410       pins_dir    <= 16'd0;
 000526     end else if (restart) begin
 000526       pc          <= start_pc;
 000526       x           <= 16'd0;
 000526       y           <= 16'd0;
 000526       osr         <= 16'd0;
 000526       osr_cnt     <= 5'd16;
 000526       isr         <= 16'd0;
 000526       isr_cnt     <= 5'd0;
 000526       dly         <= 3'd0;
 000526       last_pins   <= pins_in;
 000526       irq_waiting <= 1'b0;
 000526       stall_q     <= 1'b0;
 000526       pins_dir    <= own;
 000266     end else if (ev_fire) begin
              // pin-event vector: resynchronise to the vector, like a restart that keeps the data
 000266       pc          <= ev_pc;
 000266       isr         <= 16'd0;
 000266       isr_cnt     <= 5'd0;
 000266       dly         <= 3'd0;
 000266       irq_waiting <= 1'b0;
 000266       stall_q     <= 1'b0;
 000266       last_pins   <= pins_in;
~063634     end else if (tick) begin
 063634       last_pins <= pins_in;
 048457       if (dly != 3'd0) begin
 015177         dly <= dly - 3'd1;
 048457       end else begin
        `ifdef BUG_SIDE_ONLY_ON_DONE
                if (done) pins_out_r <= nx_pout;                               // planted bug: side-set lost while stalled
        `else
 048457         pins_out_r  <= nx_pout;
        `endif
 048457         irq_waiting <= nx_irq_waiting;
 048457         stall_q     <= !done;
 026121         if (!done) pins_dir <= side_pdir;          // side-set directions apply while stalled too
 026121         if (done) begin
 022336           pc       <= nx_pc;
 022336           x        <= nx_x;
 022336           y        <= nx_y;
 022336           osr      <= nx_osr;
 022336           osr_cnt  <= nx_osr_cnt;
 022336           isr      <= nx_isr;
 022336           isr_cnt  <= nx_isr_cnt;
 022336           pins_dir <= nx_pdir;
        `ifdef BUG_DELAY_EXTRA
                  dly      <= (dly_field != 3'd0) ? dly_field + 3'd1 : 3'd0;  // planted bug: one tick too long
        `else
 022336           dly      <= dly_field;
        `endif
                end
              end
            end
          end
        
          // timer (counts clocks while enabled) and tick divider
~143360   always @(posedge gclk_tmr) if (`PEMU_CG_ON(en_tmr)) begin
 000410     if (!rst_n) begin
 000410       timer   <= 16'd0;
 000410       div_cnt <= 17'd0;
 000410       fracc   <= 4'd0;
 000410       stretch <= 1'b0;
 000526     end else if (restart) begin
 000526       timer   <= 16'd0;
 000526       div_cnt <= div_n;         // = CLKDIV: first instruction runs on the next clock
 000526       fracc   <= 4'd0;
 000526       stretch <= 1'b0;
 142158     end else if (ev_fire) begin
~000266       if (timer != 16'hFFFF) timer <= timer + 16'd1;
 000266       div_cnt <= div_n;         // CLKDIV (next clock), or mid-bit with clock recovery
 142158     end else begin
 142158       div_cnt <= div_n;
 142158       stretch <= stretch_n;
 078524       if (tick) fracc <= frac_sum[3:0];
~142158       if (enable) begin
 000266         if (mark)                   timer <= 16'd1;     // timer = clocks elapsed since MARK
~141892         else if (timer != 16'hFFFF) timer <= timer + 16'd1;
              end
            end
          end
        
          // CRC unit
~067774   always @(posedge gclk_crc) if (`PEMU_CG_ON(en_crc)) begin
 000410     if (!rst_n) begin
 000410       crc     <= 32'd0;
 000410       crc_buf <= 16'd0;
 000410       crc_n   <= 5'd0;
 000526     end else if (restart) begin
 000526       crc_buf <= 16'd0;
 000526       crc_n   <= 5'd0;
 066678     end else if (ev_fire) begin
 000127       if (crc_busy) begin
 000033         crc     <= crc_step;
 000033         crc_buf <= crc_buf >> 1;
 000033         crc_n   <= crc_n - 5'd1;
              end
 066678     end else begin
 001227       if (crc_load) begin
 001227         crc_buf <= crc_load_bits;
 001227         crc_n   <= crc_load_n;
 055324       end else if (crc_busy) begin
 010127         crc     <= crc_step;
 010127         crc_buf <= crc_buf >> 1;
 010127         crc_n   <= crc_n - 5'd1;
              end
 047446       if (tick && (dly == 3'd0) && done && !crc_load && !crc_busy) crc <= nx_crc;
            end
          end
        
          // TX line coder (serializer)
~111295   always @(posedge gclk_txc) if (`PEMU_CG_ON(en_txc)) begin
 000410     if (!rst_n) begin
 000410       coder_own <= 1'b0;
 000410       cbuf      <= 16'd0;
 000410       ccnt      <= 5'd0;
 000410       cur       <= 1'b0;
 000410       mact      <= 1'b0;
 000410       line      <= 1'b0;
 000410       trun      <= 3'd0;
 000410       tlast     <= 1'b0;
 000410       coder_lvl <= 1'b0;
 000526     end else if (restart) begin
 000526       coder_own <= 1'b0;
 000526       cbuf      <= 16'd0;
 000526       ccnt      <= 5'd0;
 000526       mact      <= 1'b0;
 000526       cur       <= 1'b0;
 000526       line      <= pins_out_r[out_base];
 000526       coder_lvl <= pins_out_r[out_base];
 000526       trun      <= 3'd0;
 000526       tlast     <= 1'b0;
 110093     end else if (ev_fire) begin
 000266       cbuf      <= 16'd0;         // both line coders restart
 000266       ccnt      <= 5'd0;
 000266       mact      <= 1'b0;
 000266       coder_own <= 1'b0;
 000266       line      <= line_e;
 000266       coder_lvl <= line_e;
 000266       trun      <= 3'd0;
 000266       tlast     <= 1'b0;
 110093     end else begin
 000226       if (do_ins && tx_raw) coder_own <= 1'b0;
 108475       else if (tx_emit)     coder_own <= 1'b1;
 110093       cbuf      <= cbuf_n;
 110093       ccnt      <= ccnt_n;
 110093       mact      <= mact_n;
 110093       cur       <= cur_n;
 110093       line      <= line_n;
 110093       coder_lvl <= lvl_n;
 000226       if (do_ins && tx_raw) begin
 000226         trun  <= 3'd0;
 000226         tlast <= 1'b0;
 108475       end else if (tx_emit) begin
 001392         trun  <= ((tx_bit == tlast) && (trun != 3'd0)) ? trun_inc : 3'd1;
 001392         tlast <= tx_bit;
              end
            end
          end
        
          // RX line coder (deserializer)
~099019   always @(posedge gclk_rxc) if (`PEMU_CG_ON(en_rxc)) begin
 000410     if (!rst_n) begin
 000410       rbuf  <= 16'd0;
 000410       rcnt  <= 5'd0;
 000410       rprev <= 1'b0;
 000410       rrun  <= 3'd0;
 000410       rlast <= 1'b0;
 000526     end else if (restart) begin
 000526       rbuf  <= 16'd0;
 000526       rcnt  <= 5'd0;
 000526       rprev <= rx_s;
 000526       rrun  <= 3'd0;
 000526       rlast <= 1'b0;
 097817     end else if (ev_fire) begin
 000266       rbuf  <= (manch_rx && rx_sample) ? {15'd0, rx_s} : 16'd0;   // Manchester: the edge is the first bit
 000266       rcnt  <= (manch_rx && rx_sample) ? 5'd1 : 5'd0;
 000266       rprev <= rx_lvl;        // level before the edge, for NRZI decoding of the first bit
 000266       rrun  <= 3'd0;
 000266       rlast <= 1'b0;
 097817     end else begin
 097817       rbuf <= r_app ? (r_base | ({15'd0, rx_d} << rc_base)) : r_base;
              // end of a Manchester frame: a word in progress (bits waiting, or bits already in the ISR) is
              // completed with zeros (the bits above rcnt are 0)
 097817       rcnt <= r_app ? (rc_base + 5'd1) : ((rx_lost && ((rc_base != 5'd0) || (isr_cnt != 5'd0))) ? 5'd16 : rc_base);
 026150       if (rx_sample) begin
 026150         rprev <= rx_s;
 026150         rlast <= rx_d;
 026150         rrun  <= manch_rx ? 3'd0 : (((rx_d == rlast) && (rrun != 3'd0)) ? rrun_inc : 3'd1);
 065353       end else if (manch_rx && rx_code && tick) begin
 006314         rrun  <= rrun_inc;    // Manchester receive: a bit time without a mid-bit edge
              end
            end
          end
        
          // packet buffer pointer: clocked only around MEM instructions
~007088   always @(posedge gclk_buf) if (`PEMU_CG_ON(en_buf)) begin
 006152     if (!rst_n || restart) begin
 000936       bptr    <= 6'd0;
 000936       bmoved  <= 1'b1;
 000936       bmoved2 <= 1'b1;
 000936       buf_act <= 1'b0;
 006152     end else begin
 006152       bmoved2 <= bmoved;
 000492       if (mem_ins && (arg[7:6] == 2'd2)) bptr <= arg[5:0];
 004668       else if (mem_ins && !arg[7])       bptr <= bptr + 6'd1;     // read and write step the pointer
 006152       bmoved <= mem_ins && (arg[7:6] != 2'd3);
 004205       if (HAS_PBUF && exec && (op == OP_MEM)) buf_act <= 1'b1;                // asked for on the first try
            end
          end
        `undef PEMU_CG_ON
        
        endmodule
        
