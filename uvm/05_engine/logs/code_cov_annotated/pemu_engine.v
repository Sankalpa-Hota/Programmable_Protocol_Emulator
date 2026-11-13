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
 054779     input  wire        clk,
~000026     input  wire        rst_n,
        
            // control from the host
 000925     input  wire        enable,
 000200     input  wire        restart,
 000204     input  wire        fifo_clear,
        
            // configuration
~000029     input  wire [15:0] clkdiv,
 000008     input  wire [3:0]  clkfrac,      // fractional divider: average tick period = CLKDIV + 1 + CLKFRAC/16 clocks
 000037     input  wire [5:0]  wrap_top,
~000021     input  wire [5:0]  wrap_bot,
 000022     input  wire [5:0]  start_pc,
 000032     input  wire [3:0]  out_base,
 000019     input  wire [4:0]  out_count,
 000026     input  wire [3:0]  set_base,
 000018     input  wire [2:0]  set_count,
 000021     input  wire [3:0]  side_base,
 000017     input  wire [1:0]  side_count,
 000018     input  wire        side_dir,     // 1: side-set drives pin directions (open-drain clocks)
 000024     input  wire [3:0]  in_base,
 000022     input  wire [3:0]  jmp_pin,
 000030     input  wire [13:0] shiftcfg,
 000021     input  wire [31:0] poly,
 000022     input  wire [15:0] own,          // owned pins: they become outputs on restart
 000025     input  wire        ev_en,        // pin-event vector: when pin ev_pin changes to level ev_pol,
 000023     input  wire        ev_pol,       //   the engine jumps to ev_pc from any state (waits, delays,
 000026     input  wire [3:0]  ev_pin,       //   stalls), dropping partial ISR bits; registers, OSR and
 000023     input  wire [5:0]  ev_pc,        //   FIFOs are kept; one-shot, re-armed by SET EVENT, 1
            // line coder (SETCFG[15:7])
 000026     input  wire [1:0]  tx_mode,      // 0 off (OUT PINS writes pins), 1 serial, 2 NRZI, 3 Manchester
 000024     input  wire        tx_diff,      // also drive pin OUT_BASE+1 with the complement
 000025     input  wire [2:0]  stuff_n,      // 0 off, else bit stuffing after N bits (TX) / destuffing (RX)
 000020     input  wire        stuff_any,    // 1: N equal bits (CAN rule), 0: N ones (USB rule)
 000026     input  wire        rx_sync,      // re-align the divider to mid-bit on transitions of IN_BASE
 000028     input  wire        rx_code,      // IN PINS reads the RX deserializer
 000017     input  wire        rx_nrzi,      // NRZI-decode received bits (also implied by tx_mode = 2)
        
            // program memory (synchronous read: instr is the word at the fetch_pc of the previous clock)
 004355     output wire [5:0]  fetch_pc,
 008030     output wire        fetch_en,     // the PC can change at the next edge: read the program memory
 003767     input  wire [15:0] instr,
 004047     output wire [5:0]  dbg_pc,
        
            // pins
 002896     input  wire [15:0] pins_in,
 000155     output wire [15:0] pins_out,
 000200     output reg  [15:0] pins_dir,
        
            // shared IRQ flags
 000335     input  wire [7:0]  irq_in,
 000030     output reg  [7:0]  irq_set,
 000028     output reg  [7:0]  irq_clr,
        
            // host side of the FIFOs
 004487     input  wire        tx_push,
 003694     input  wire [15:0] tx_wdata,
 000329     output wire        tx_full,
 004731     input  wire        rx_pop,
 000146     output wire [15:0] rx_rdata,
 000447     output wire        rx_empty,
        
            // packet buffer: the program memory of the partner engine, lent while that engine is stopped
 000491     output wire [5:0]  buf_addr,     // word address (the pointer)
 000608     output wire        buf_we,       // MEM WRITE completes this clock
 000565     output wire [15:0] buf_wdata,
 000037     output reg         buf_act,      // a MEM instruction ran since restart: ask for the partner's memory
 001192     output wire        buf_rd,       // the pointer moved: the lent memory must read the new word
 001511     input  wire        buf_ok,       // the partner's memory takes buf_addr / buf_we this clock
 001509     input  wire        buf_rvalid,   // buf_q (the top level's capture of the partner's memory output) is
                                             //   the word at buf_addr if the pointer has not moved for two clocks
 000436     input  wire [15:0] buf_q,
        
            // debug / status
 000560     output wire [15:0] dbg_x,
 000823     output wire [31:0] dbg_crc,
 001407     output wire        stalled,
 002256     output wire        dly_pending
        );
        
          // optional units: a unit left out sees a constant configuration and is pruned by synthesis
~000026   wire [1:0]  tx_mode_e = (HAS_LINE_CODER || (tx_mode == 2'd0)) ? tx_mode : 2'd1;
~000026   wire [2:0]  stuff_n_e = HAS_LINE_CODER ? stuff_n : 3'd0;
~000026   wire        rx_nrzi_e = HAS_LINE_CODER ? rx_nrzi : 1'b0;
~000026   wire        tx_diff_e = HAS_LINE_CODER ? tx_diff : 1'b0;
~000026   wire [31:0] poly_e    = HAS_CRC ? poly : 32'd0;
        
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
        
 000023   wire       out_right  = shiftcfg[0];
 000030   wire       in_right   = shiftcfg[1];
 000021   wire       autopull   = shiftcfg[2];
 000022   wire       autopush   = shiftcfg[3];
 000134   wire [4:0] pull_th    = (shiftcfg[7:4] == 4'd0) ? 5'd16 : {1'b0, shiftcfg[7:4]};
 000136   wire [4:0] push_th    = (shiftcfg[11:8] == 4'd0) ? 5'd16 : {1'b0, shiftcfg[11:8]};
 000019   wire       crc_on_out = HAS_CRC && shiftcfg[12];
 000014   wire       crc_on_in  = HAS_CRC && shiftcfg[13];
        
 003622   wire [3:0] op   = instr[15:12];
 002484   wire [2:0] ds   = instr[11:9];
 003767   wire [8:0] arg  = instr[8:0];
 003748   wire [4:0] nbit = {1'b0, arg[3:0]} + 5'd1;   // 1..16 for IN / OUT
          // nbit ones (bit k set when arg[3:0] >= k): decoded from the field, no adder in front
~003279   reg  [15:0] nmask;
          integer     nk;
 000416   always @* for (nk = 0; nk < 16; nk = nk + 1) nmask[nk] = (arg[3:0] >= nk);
        
          // ------------------------------------------------------------------
          // state
          // ------------------------------------------------------------------
 004047   reg [5:0]  pc;
 000560   reg [15:0] x;
 000392   reg [15:0] y;
 000104   reg [15:0] osr;
 000159   reg [4:0]  osr_cnt;
 000565   reg [15:0] isr;
 000340   reg [4:0]  isr_cnt;
 003732   reg [2:0]  dly;
~013625   reg [16:0] div_cnt;              // 17 bits: a stretched period of the largest divider still fits
 000838   reg [3:0]  fracc;                // fractional divider accumulator
 000496   reg        stretch;              // this tick period is one clock longer
 000039   reg        coder_own;            // the line coder drives its pins (until a raw pin write)
~024412   reg [15:0] timer;
 000823   reg [31:0] crc;
 000443   reg [15:0] crc_buf;
 001910   reg [4:0]  crc_n;
 001811   reg [15:0] last_pins;
 000033   reg        irq_waiting;
 001407   reg        stall_q;
 002909   reg        ev_last;              // event pin level at the previous clock
 000168   reg        ev_arm;               // event vector armed (one-shot)
 000120   reg [15:0] pins_out_r;           // pin values written by instructions and side-set
 000491   reg [5:0]  bptr;                 // packet buffer pointer
 001192   reg        bmoved;               // the pointer changed at the last clock edge: buf_q is not yet its word
 001191   reg        bmoved2;              // ... or at the edge before (the top level captures the word one clock later)
          // TX line coder: serializer
 000129   reg [15:0] cbuf;                 // bits waiting, next bit in bit 0
 000253   reg [4:0]  ccnt;
 000134   reg        cur;                  // bit being sent (Manchester)
 000045   reg        mact;                 // a coded bit period is in progress
 000172   reg        line;                 // line level (NRZI state / idle level)
 000184   reg [2:0]  trun;                 // run length of equal transmitted bits
 000140   reg        tlast;
 000172   reg        coder_lvl;            // registered coder output
 000079   reg        line_pend;            // a raw pin write just set the line: its level is in line_wr
 000010   reg        line_wr;              // the line level that raw write set, captured in the write clock
          // RX line coder: deserializer
 000242   reg [15:0] rbuf;                 // received bits, first in bit 0
 001860   reg [4:0]  rcnt;
 001115   reg        rprev;                // previous sample (NRZI decode)
 002429   reg [2:0]  rrun;
 001310   reg        rlast;
 002927   reg        rx_lvl;               // IN_BASE level at the previous clock (clock recovery)
        
          assign dbg_pc      = pc;
          assign dbg_x       = x;
          assign dbg_crc     = crc;
          assign stalled     = stall_q;
          assign dly_pending = (dly != 3'd0);
        
 000424   wire crc_busy = (crc_n != 5'd0);
        
          // ------------------------------------------------------------------
          // FIFOs
          // ------------------------------------------------------------------
 000146   wire [15:0] tx_head;
 000231   wire        tx_empty;
 000009   wire        rx_full;
 000291   reg         tx_pop_eng;
 000493   reg         rx_push_eng;
 000213   reg  [15:0] rx_wdata_eng;
        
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
 071989   function [15:0] rev16;
            input [15:0] v;
 071989     integer k;
 071989     begin
 1151824       for (k = 0; k < 16; k = k + 1) rev16[k] = v[15-k];
            end
          endfunction
        
          // n ones from bit 0 up (all ones for n >= 16), as a thermometer code: bit k is (n > k).
          // Sixteen small comparators instead of a shifter and a subtractor.
 044399   function [15:0] lowmask;
            input [4:0] n;
 044399     integer k;
 044399     begin
 710384       for (k = 0; k < 16; k = k + 1) lowmask[k] = (n > k);
            end
          endfunction
        
          // rotate left: the upper half of {v, v} shifted left (no 16 - s subtractor)
 088798   function [15:0] rotl16;
            input [15:0] v;
            input [3:0]  s;
 088798     reg   [31:0] d;
 088798     begin
 088798       d      = {v, v} << s;
 088798       rotl16 = d[31:16];
            end
          endfunction
        
          // write the low n bits of val into vec starting at position base (wrapping):
          // rotate the value and a mask of n ones by base, then merge
 044399   function [15:0] put_bits;
            input [15:0] vec;
            input [15:0] val;
            input [3:0]  base;
            input [4:0]  n;
 044399     reg   [15:0] m;
 044399     begin
 044399       m        = rotl16(lowmask(n), base);
 044399       put_bits = (vec & ~m) | (rotl16(val, base) & m);
            end
          endfunction
        
          // pins rotated so that bit 0 is pin in_base
 002896   wire [31:0] pins_dbl = {pins_in, pins_in};
 002927   wire [15:0] pins_rot = pins_dbl[{1'b0, in_base} +: 16];
        
        `ifdef BUG_NO_PULL_JUSTIFY
          wire [15:0] pull_word = tx_head;                                       // planted bug: no justification
        `else
 037398   wire [15:0] pull_word = out_right ? tx_head : (tx_head << (5'd16 - pull_th));
        `endif
        
          // ------------------------------------------------------------------
          // tick generation
          // ------------------------------------------------------------------
~000525   wire [16:0] tgt   = {1'b0, clkdiv} + {16'd0, stretch};   // last count of this tick period
 007896   wire tick  = enable && (div_cnt == tgt);
 000844   wire [4:0]  frac_sum  = {1'b0, fracc} + {1'b0, clkfrac};
 054662   wire        stretch_n = restart ? 1'b0 : (tick ? frac_sum[4] : stretch);
        `ifdef BUG_EVENT_LEVEL
          wire ev_fire = enable && ev_en && ev_arm && (pins_in[ev_pin] == ev_pol);         // planted bug: level, not edge
        `else
 000137   wire ev_fire = enable && ev_en && ev_arm && (pins_in[ev_pin] == ev_pol) && (ev_last != ev_pol);
        `endif
 007483   wire exec  = tick && (dly == 3'd0) && !restart && !ev_fire;
        
          // ---------------- line coder (combinational part) ----------------
 000033   wire        tx_on     = (tx_mode_e != 2'd0);
        `ifdef BUG_STUFF_LATE
          wire        stuff_due = (stuff_n_e != 3'd0) && (trun == stuff_n_e + 3'd1) && (stuff_any || tlast);   // planted bug
        `else
 000022   wire        stuff_due = (stuff_n_e != 3'd0) && (trun == stuff_n_e) && (stuff_any || tlast);
        `endif
 000469   wire        tx_emit   = tick && tx_on && !restart && !ev_fire && ((ccnt != 5'd0) || stuff_due);
 000458   wire        tx_pop    = tx_emit && !stuff_due;
 034144   wire        tx_bit    = stuff_due ? ~tlast : cbuf[0];
 000248   wire [4:0]  c_base    = ccnt - {4'd0, tx_pop};
 086812   wire [15:0] b_base    = tx_pop ? (cbuf >> 1) : cbuf;
        
 002927   wire        rx_s      = pins_in[in_base];
 000014   wire        manch_rx  = (tx_mode_e == 2'd3);
 031336   wire        rx_d      = manch_rx ? rx_s :                                // Manchester: the level after the mid-bit edge
 018976                           (((tx_mode_e == 2'd2) || rx_nrzi_e) ? (rx_s == rprev) : rx_s);   // NRZI: no change = 1
 000636   wire        r_stuff   = !manch_rx && (stuff_n_e != 3'd0) && (rrun == stuff_n_e) && (stuff_any || rlast);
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
~000020   wire [16:0] rx_win    = {1'b0, clkdiv} - {3'd0, clkdiv[15:2]};
        `ifdef BUG_MANCH_RX_NO_WINDOW
          wire        rx_mid    = 1'b1;                                            // planted bug: boundary edges count too
        `else
 001893   wire        rx_mid    = !manch_rx || ev_fire || (rrun != 3'd0) || (div_cnt >= rx_win);
        `endif
 002980   wire        rx_resync = rx_sync && (rx_s != rx_lvl) && rx_mid;
~000148   wire [16:0] rx_reload = manch_rx ? 17'd0 : {2'b0, clkdiv[15:1]};       // Manchester: restart at the edge
 059666   wire        rx_sample = manch_rx ? (rx_resync && rx_code && !restart)
 059666                                    : (tick && rx_code && !restart && !ev_fire);
 000075   wire        rx_lost   = manch_rx && rx_code && (rrun >= 3'd2);           // two bit times without a mid-bit edge
        
          // side-set and delay split of the DS field
 001588   wire [2:0] side_val  = ds >> (3 - side_count);
 000040   wire [2:0] dly_mask  = 3'b111 >> side_count;
 001801   wire [2:0] dly_field = ds & dly_mask;
        
          // ------------------------------------------------------------------
          // CRC step (1 bit per clock, reflected form)
          // ------------------------------------------------------------------
          // CRC width follows the polynomial: in reflected form the top set bit of POLY is
          // bit (width - 1), so smearing it to the right gives the mask of used CRC bits.
          // crc_mask[i] = OR of poly_e[31:i], built as a chain (31 two-input ORs; POLY is configuration,
          // so the chain's depth does not matter).
~000016   wire [31:0] crc_mask;
          assign crc_mask[31] = poly_e[31];
          genvar gm;
          generate
            for (gm = 0; gm < 31; gm = gm + 1) begin : g_crc_mask
              assign crc_mask[gm] = crc_mask[gm + 1] | poly_e[gm];
            end
          endgenerate
 000861   wire [31:0] crc_step = ((crc >> 1) ^ (((crc[0] ^ crc_buf[0]) != 1'b0) ? poly_e : 32'd0)) & crc_mask;
        
          // ------------------------------------------------------------------
          // execute (combinational)
          // ------------------------------------------------------------------
 005319   reg        done;
 004533   reg [5:0]  nx_pc;
 000641   reg [15:0] nx_x, nx_y, nx_osr, nx_isr;
 000356   reg [4:0]  nx_osr_cnt, nx_isr_cnt;
 000209   reg [15:0] nx_pout, nx_pdir, side_pdir;
 000825   reg [31:0] nx_crc;
 000429   reg        crc_load;
 000123   reg [15:0] crc_load_bits;
 000239   reg [4:0]  crc_load_n;
 000102   reg        mark;
 000036   reg        nx_irq_waiting;
        
          // scratch values
 005159   reg [15:0] src_v;
 001964   reg [15:0] val;
 000126   reg [15:0] osr_s;
 000252   reg [4:0]  cnt_s;
 001646   reg [4:0]  cnt_sum;
 001183   reg [15:0] isr_s;
 000705   reg        need_crc;
 001337   reg        cond;
 000531   reg [3:0]  wpin;
 000888   reg [2:0]  mov_dst;
          // one shared pin-write unit for OUT / MOV / SET to pins or pin directions
 002737   reg [15:0] side_res;
          // shared shift datapath (OUT and IN never execute in the same tick)
 000159   reg [15:0] osr_in;               // OSR after an autopull refill (OUT)
 003939   reg [15:0] in_val;               // IN source bits, masked to n
~000782   reg [31:0] shl32;                // {16'b0, OSR or ISR} << n
~002231   reg [31:0] shr32;                // {0, OSR} or {IN bits, ISR} >> n
 000709   reg [15:0] wire_bits;            // OUT bits in the order they leave (CRC feed, serializer)
 000200   reg [15:0] push_raw;             // word to push, before right-justification
 000216   reg [4:0]  push_cnt;
          // line coder requests from the instruction being executed
 000045   reg        tx_app;               // OUT PINS appends bits to the serializer
 000022   reg [15:0] tx_app_bits;
 000024   reg [4:0]  tx_app_n;
 000084   reg        tx_raw;               // SET / MOV PINS wrote the coder pin directly
 000240   reg        rx_take;              // IN PINS takes bits from the deserializer
 000216   reg [4:0]  rx_take_n;
 000160   reg        ev_arm_wr;            // SET EVENT
 000139   reg        ev_arm_val;
 000390   reg        pw_en;
 000173   reg        pw_dir;
 000186   reg [15:0] pw_val;
 000228   reg [3:0]  pw_base;
 000200   reg [4:0]  pw_n;
        
 105016   always @* begin
 105016     done           = 1'b0;
        `ifdef BUG_WRAP_IGNORED
            nx_pc          = pc + 6'd1;                                          // planted bug: no wrap
        `else
 105016     nx_pc          = (pc == wrap_top) ? wrap_bot : pc + 6'd1;
        `endif
 105016     nx_x           = x;
 105016     nx_y           = y;
 105016     nx_osr         = osr;
 105016     nx_osr_cnt     = osr_cnt;
 105016     nx_isr         = isr;
 105016     nx_isr_cnt     = isr_cnt;
 105016     nx_pout        = pins_out_r;
 105016     nx_pdir        = pins_dir;
 105016     side_pdir      = pins_dir;
 105016     nx_crc         = crc;
 105016     crc_load       = 1'b0;
 105016     crc_load_bits  = 16'd0;
 105016     crc_load_n     = 5'd0;
 105016     mark           = 1'b0;
 105016     nx_irq_waiting = irq_waiting;
 105016     side_res       = 16'd0;
 105016     tx_app         = 1'b0;
 105016     tx_app_bits    = 16'd0;
 105016     tx_app_n       = 5'd0;
 105016     tx_raw         = 1'b0;
 105016     rx_take        = 1'b0;
 105016     rx_take_n      = 5'd0;
 105016     ev_arm_wr      = 1'b0;
 105016     ev_arm_val     = 1'b0;
 105016     pw_en          = 1'b0;
 105016     pw_dir         = 1'b0;
 105016     pw_val         = 16'd0;
 105016     pw_base        = 4'd0;
 105016     pw_n           = 5'd0;
 105016     irq_set        = 8'd0;
 105016     irq_clr        = 8'd0;
 105016     tx_pop_eng     = 1'b0;
 105016     rx_push_eng    = 1'b0;
 105016     rx_wdata_eng   = 16'd0;
 105016     src_v          = 16'd0;
 105016     val            = 16'd0;
 105016     osr_s          = osr;
 105016     cnt_s          = osr_cnt;
 105016     cnt_sum        = 5'd0;
 105016     isr_s          = isr;
 105016     need_crc       = 1'b0;
 105016     cond           = 1'b0;
 105016     wpin           = 4'd0;
 105016     mov_dst        = 3'd0;
        
            // common source selector for IN and MOV
 105016     case ((op == OP_MOV) ? arg[2:0] : arg[8:6])
 034189       3'd0: src_v = pins_rot;
 011552       3'd1: src_v = x;
 014395       3'd2: src_v = y;
 010626       3'd3: src_v = 16'd0;
 009945       3'd4: src_v = timer;
 008799       3'd5: src_v = crc[15:0];
 006850       3'd6: src_v = isr;
 008660       3'd7: src_v = osr;
            endcase
        
            // ---- shared datapath, computed once for the current instruction ----
 105016     osr_in    = (autopull && (osr_cnt >= pull_th)) ? pull_word : osr;
 105016     in_val    = ((rx_code && (arg[8:6] == 3'd0)) ? rbuf : src_v) & nmask;
            // shift by nbit = arg + 1 as a fixed 1-bit shift then a shift by arg: the shifter's
            // select lines come straight from the instruction field, not through an adder
 105016     shl32     = {15'd0, (op == OP_OUT) ? osr_in : isr, 1'b0} << arg[3:0];
 105016     shr32     = {1'b0, ((op == OP_OUT) ? {16'd0, osr_in} : {in_val, isr}) >> 1} >> arg[3:0];
 105016     wire_bits = out_right ? (osr_in & nmask) : (rev16(osr_in) & nmask);
 105016     push_raw  = 16'd0;
 105016     push_cnt  = 5'd0;
        
 061469     if (exec) begin
              // side-set is applied every time the instruction is tried
 043547       side_res = put_bits(side_dir ? pins_dir : pins_out_r, {13'd0, side_val}, side_base, {3'd0, side_count});
 032290       if (side_dir) side_pdir = side_res;
 032290       else          nx_pout   = side_res;
 043547       nx_pdir = side_pdir;
        
 043547       case (op)
                // ------------------------------------------------------------
 003953         OP_JMP: begin
 003953           done = 1'b1;
 003953           case (arg[8:6])
 001086             3'd0: cond = 1'b1;
 000127             3'd1: cond = (x == 16'd0);
        `ifdef BUG_XDEC_BEFORE_TEST
                    3'd2: begin cond = (x != 16'd1); nx_x = x - 16'd1; end   // planted bug: tests the decremented value
        `else
 000094             3'd2: begin cond = (x != 16'd0); nx_x = x - 16'd1; end
        `endif
 000192             3'd3: cond = (y == 16'd0);
 001339             3'd4: begin cond = (y != 16'd0); nx_y = y - 16'd1; end
 000175             3'd5: cond = (x != y);
 000173             3'd6: cond = pins_in[jmp_pin];
        `ifdef BUG_OSRE_COND
                    3'd7: cond = (osr_cnt <= pull_th);                          // planted bug: off by one
        `else
 000767             3'd7: cond = (osr_cnt < pull_th);
        `endif
                  endcase
 003432           if (cond) nx_pc = arg[5:0];
                end
        
                // ------------------------------------------------------------
 009098         OP_WAIT: begin
 009098           case (arg[7:6])
 001894             2'd0: begin
 001894               wpin = arg[3:0];
 001894               done = (pins_in[wpin] == arg[8]);
                    end
 002003             2'd1: begin
 002003               wpin = in_base + arg[3:0];
 002003               done = (pins_in[wpin] == arg[8]);
                    end
 003109             2'd2: begin
 003109               done = (irq_in[arg[2:0]] == arg[8]);
        `ifndef BUG_IRQ_WAIT_NO_CLEAR
 003033               if (done && arg[8]) irq_clr[arg[2:0]] = 1'b1;
        `endif
                    end
 002092             2'd3: begin
 002092               wpin = in_base + arg[3:0];
        `ifdef BUG_EDGE_AS_LEVEL
                      done = (pins_in[wpin] == arg[8]);                         // planted bug: level, not edge
        `else
 002092               done = (last_pins[wpin] != arg[8]) && (pins_in[wpin] == arg[8]);
        `endif
                    end
                  endcase
                end
        
                // ------------------------------------------------------------
 008165         OP_IN: begin
 008165           val = in_val;                                         // pins / X / Y / ... or decoded line bits
 006873           if (in_right) isr_s = shr32[15:0];                    // (isr >> n) | (val << (16 - n))
 001292           else          isr_s = shl32[15:0] | val;              // (isr << n) | val
 008165           cnt_sum = (({1'b0, isr_cnt} + {1'b0, nbit}) > 6'd16) ? 5'd16 : isr_cnt + nbit;
 008165           need_crc = crc_on_in || (arg[8:6] == 3'd5);
 000772           if (need_crc && crc_busy) begin
 000772             done = 1'b0;
 005405           end else if (rx_code && (arg[8:6] == 3'd0) && (rcnt < nbit)) begin
 005405             done = 1'b0;                              // wait for enough decoded bits
        `ifndef BUG_AUTOPUSH_NO_STALL
~001988           end else if (autopush && (cnt_sum >= push_th) && rx_full) begin
%000000             done = 1'b0;
        `endif
 001988           end else begin
 001988             done = 1'b1;
 001256             if (rx_code && (arg[8:6] == 3'd0)) begin
 000732               rx_take   = 1'b1;
 000732               rx_take_n = nbit;
                    end
 001564             if (crc_on_in) begin
 000424               crc_load      = 1'b1;
 000424               crc_load_bits = val;
 000424               crc_load_n    = nbit;
                    end
 001530             if (autopush && (cnt_sum >= push_th)) begin
 000458               rx_push_eng  = 1'b1;
 000458               push_raw     = isr_s;
 000458               push_cnt     = cnt_sum;
 000458               nx_isr       = 16'd0;
 000458               nx_isr_cnt   = 5'd0;
 001530             end else begin
 001530               nx_isr     = isr_s;
 001530               nx_isr_cnt = cnt_sum;
                    end
                  end
                end
        
                // ------------------------------------------------------------
 001641         OP_OUT: begin
 000832           if (autopull && (osr_cnt >= pull_th)) cnt_s = 5'd0;
 000997           if (out_right) begin
 000997             val   = osr_in & nmask;
 000997             osr_s = shr32[15:0];                                // osr >> n
 000644           end else begin
 000644             val   = shl32[31:16];                               // osr >> (16 - n)
 000644             osr_s = shl32[15:0];                                // osr << n
                  end
 001641           cnt_sum  = (({1'b0, cnt_s} + {1'b0, nbit}) > 6'd16) ? 5'd16 : cnt_s + nbit;
 001641           need_crc = crc_on_out || (arg[8:6] == 3'd7);
 000264           if (autopull && (osr_cnt >= pull_th) && tx_empty) begin
 000264             done = 1'b0;
 000447           end else if (need_crc && crc_busy) begin
 000447             done = 1'b0;
~000930           end else if (tx_on && (arg[8:6] == 3'd0) && (({1'b0, c_base} + {1'b0, nbit}) > 6'd16)) begin
%000000             done = 1'b0;                              // serializer full
 000930           end else begin
 000930             done = 1'b1;
 000656             if (autopull && (osr_cnt >= pull_th)) tx_pop_eng = 1'b1;
 000930             nx_osr     = osr_s;
 000930             nx_osr_cnt = cnt_sum;
 000477             if (need_crc) begin
 000477               crc_load      = 1'b1;
        `ifdef BUG_CRC_MSB_ORDER
                      crc_load_bits = val;                                       // planted bug: wrong bit order for MSB-first
        `else
 000477               crc_load_bits = wire_bits;
        `endif
 000477               crc_load_n    = nbit;
                    end
 000930             case (arg[8:6])
 000106               3'd0: begin
 000062                 if (tx_on) begin                      // bits go to the line coder, in wire order
 000062                   tx_app      = 1'b1;
 000062                   tx_app_bits = wire_bits;
 000062                   tx_app_n    = nbit;
 000044                 end else begin
 000044                   pw_en = 1'b1; pw_val = val; pw_base = out_base; pw_n = nbit;
                        end
                      end
 000097               3'd1: nx_x = val;
 000167               3'd2: nx_y = val;
 000116               3'd4: begin pw_en = 1'b1; pw_dir = 1'b1; pw_val = val; pw_base = out_base; pw_n = nbit; end
 000092               3'd5: nx_pc = val[5:0];
 000119               3'd6: begin nx_isr = val; nx_isr_cnt = nbit; end
 000233               default: ;
                    endcase
                  end
                end
        
                // ------------------------------------------------------------
 001970         OP_PP: begin
 001245           if (!arg[8]) begin
                    // PUSH
 000217             if (arg[7] && (isr_cnt < push_th)) begin
 000217               done = 1'b1;
 000599             end else if (rx_full) begin
 000429               done = !arg[6];
 000321               if (done) begin
 000108                 nx_isr     = 16'd0;
 000108                 nx_isr_cnt = 5'd0;
                      end
 000599             end else begin
 000599               done         = 1'b1;
 000599               rx_push_eng  = 1'b1;
 000599               push_raw     = isr;
 000599               push_cnt     = isr_cnt;
 000599               nx_isr       = 16'd0;
 000599               nx_isr_cnt   = 5'd0;
                    end
 000725           end else begin
                    // PULL
 000146             if (arg[7] && (osr_cnt < pull_th)) begin
 000146               done = 1'b1;
 000331             end else if (tx_empty) begin
 000248               done = !arg[6];
 000245               if (done) begin
 000003                 nx_osr     = x;           // filler from X; the OSR stays marked empty, so a program
 000003                 nx_osr_cnt = 5'd16;       // can tell an underrun (jmp !osre, pull ifempty)
                      end
 000331             end else begin
 000331               done       = 1'b1;
 000331               tx_pop_eng = 1'b1;
 000331               nx_osr     = pull_word;
 000331               nx_osr_cnt = 5'd0;
                    end
                  end
                end
        
                // ------------------------------------------------------------
 004792         OP_MOV: begin
 004792           case (arg[5:4])
 000329             2'd1:    val = ~src_v;
 000586             2'd3:    val = (arg[2:0] == 3'd6) ? {11'd0, isr_cnt} :          // %isr: bits in ISR
 000537                            (arg[2:0] == 3'd7) ? {11'd0, osr_cnt} : src_v;   // %osr: bits shifted out of OSR
 000742             2'd2:    val = rev16(src_v);
 003135             default: val = src_v;
                  endcase
 004792           mov_dst  = arg[8:6];
 004792           need_crc = (arg[2:0] == 3'd5) || (mov_dst == 3'd3);
 000691           if (need_crc && crc_busy) begin
 000691             done = 1'b0;
 003723           end else if (tx_on && (mov_dst == 3'd0) && ((ccnt != 5'd0) || stuff_due)) begin
 000378             done = 1'b0;                              // raw pin write waits for the coder to drain
 003723           end else begin
 003618             if (tx_on && (mov_dst == 3'd0)) tx_raw = 1'b1;
 003723             done = 1'b1;
 003723             case (mov_dst)
 000231               3'd0: begin pw_en = 1'b1; pw_val = val; pw_base = out_base; pw_n = out_count; end
 001282               3'd1: nx_x = val;
 000053               3'd2: nx_y = val;
 000087               3'd3: nx_crc = {((arg[5:4] == 2'd1) ? 16'hFFFF : 16'h0000), val} & crc_mask;
 000130               3'd4: begin pw_en = 1'b1; pw_dir = 1'b1; pw_val = val; pw_base = out_base; pw_n = out_count; end
 000322               3'd5: nx_pc = val[5:0];
 001496               3'd6: begin nx_isr = val; nx_isr_cnt = 5'd0; end
 000122               3'd7: begin nx_osr = val; nx_osr_cnt = 5'd0; end
                    endcase
                  end
                end
        
                // ------------------------------------------------------------
 002182         OP_IRQ: begin
 002182           case (arg[7:6])
 000216             2'd0: begin done = 1'b1; irq_set[arg[2:0]] = 1'b1; end
 000142             2'd1: begin done = 1'b1; irq_clr[arg[2:0]] = 1'b1; end
 001663             2'd2: begin
 000079               if (!irq_waiting) begin
 000079                 irq_set[arg[2:0]] = 1'b1;
 000079                 nx_irq_waiting    = 1'b1;
 001522               end else if (!irq_in[arg[2:0]]) begin
 000062                 done           = 1'b1;
 000062                 nx_irq_waiting = 1'b0;
                      end
                    end
 000161             default: done = 1'b1;
                  endcase
                end
        
                // ------------------------------------------------------------
 001171         OP_SET: begin
 001171           done = !(tx_on && (arg[8:6] == 3'd0) && ((ccnt != 5'd0) || stuff_due));   // raw write waits for the coder
 001171           case (arg[8:6])
 000220             3'd0: if (done) begin
 000196               pw_en = 1'b1; pw_val = {10'd0, arg[5:0]}; pw_base = set_base; pw_n = {2'd0, set_count};
 000196               tx_raw = tx_on;
                    end
 000089             3'd1: nx_x = {10'd0, arg[5:0]};
 000050             3'd2: nx_y = {10'd0, arg[5:0]};
 000334             3'd3: begin ev_arm_wr = 1'b1; ev_arm_val = arg[0]; end
 000135             3'd4: begin pw_en = 1'b1; pw_dir = 1'b1; pw_val = {10'd0, arg[5:0]}; pw_base = set_base; pw_n = {2'd0, set_count}; end
 000343             default: ;
                  endcase
                end
        
                // ------------------------------------------------------------
 000906         OP_LDI: begin
 000906           done = 1'b1;
 000569           if (arg[8]) nx_y = {8'd0, arg[7:0]};
 000337           else        nx_x = {8'd0, arg[7:0]};
                end
        
 000215         OP_MARK: begin
 000215           done = 1'b1;
 000215           mark = 1'b1;
                end
        
                // ------------------------------------------------------------
~008733         OP_MEM: if (!HAS_PBUF) done = 1'b1; else begin
 008733           case (arg[7:6])
 004049             2'd0: begin                                       // MEM READ: OSR = word at the pointer
        `ifdef BUG_MEM_READ_EARLY
                      done = buf_rvalid;                              // planted bug: ignores the memory's latency
        `else
 004049               done = buf_rvalid && !bmoved && !bmoved2;
        `endif
 002892               if (done) begin nx_osr = buf_q; nx_osr_cnt = 5'd0; end
                    end
 002676             2'd1: begin                                       // MEM WRITE: word at the pointer = ISR
 002676               done = buf_ok;
 001467               if (done) begin nx_isr = 16'd0; nx_isr_cnt = 5'd0; end
                    end
 000926             2'd2: done = 1'b1;                                // MEM SEEK n
 001082             default: begin done = 1'b1; nx_x = {10'd0, bptr}; end   // MEM TELL: X = pointer
                  endcase
                end
        
 000721         default: done = 1'b1;   // reserved opcodes act as NOP
              endcase
        
              // one shared right-justification shifter for autopush and PUSH
 042490       if (rx_push_eng) rx_wdata_eng = (in_right && (push_cnt != 5'd0)) ? (push_raw >> (5'd16 - push_cnt)) : push_raw;
        
              // the single shared pin-write unit (instruction writes win over side-set)
 042695       if (pw_en) begin
 000471         if (pw_dir) nx_pdir = put_bits(nx_pdir, pw_val, pw_base, pw_n);
 000471         else        nx_pout = put_bits(nx_pout, pw_val, pw_base, pw_n);
              end
            end
          end
        
          wire _unused_shr = &{shr32[31:16], 1'b0};    // only the low half of the right shift is used
        
          // Address for the synchronous program memory: the PC this engine will have after the
          // coming clock edge, so the memory output always holds the instruction at PC.
 104216   assign fetch_pc = restart ? start_pc : (ev_fire ? ev_pc : ((exec && done) ? nx_pc : pc));
          // The PC changes only on reset, restart, an event or a tick, so the memory only needs a read
          // then; in other cycles its output still holds the instruction at PC. These signals are early
          // in the cycle (no instruction decode), so the read enable adds no delay to the critical paths.
          assign fetch_en = !rst_n || restart || ev_fire || tick;
        
          // ------------------------------------------------------------------
          // next-state helpers for the divider and the line coder
          // ------------------------------------------------------------------
 005319   wire        do_ins = exec && done;                       // an instruction completes this clock
        
          // packet buffer outputs (the pointer registers are a gated group below)
 001553   wire        mem_ins = HAS_PBUF && do_ins && (op == OP_MEM);
          assign buf_addr  = bptr;
          assign buf_we    = mem_ins && (arg[7:6] == 2'd1);
          assign buf_wdata = isr;
          assign buf_rd    = bmoved;
        
~086567   wire [16:0] div_n = restart ? {1'b0, clkdiv} :
 077966                       (!enable ? div_cnt :
 069188                       (rx_resync ? rx_reload :             // clock recovery
 068882                       (ev_fire ? tgt :
 037351                       ((div_cnt == tgt) ? 17'd0 : div_cnt + 17'd1))));
        
          // serializer
 000045   wire        tx_append = do_ins && tx_app;
 104954   wire [15:0] cbuf_n    = tx_append ? (b_base | (tx_app_bits << c_base)) : b_base;
 104954   wire [4:0]  ccnt_n    = tx_append ? (c_base + tx_app_n) : c_base;
 104851   wire        mact_n    = (do_ins && tx_raw) ? 1'b0 : (tx_emit ? 1'b1 : ((tick && tx_on) ? 1'b0 : mact));
 086784   wire        cur_n     = tx_emit ? tx_bit : cur;
          // A raw write sets the line to the written pin level. Taking it from pins_out_r one clock
          // later (line_e) keeps the pin-write unit out of the line-coder flops (slow-corner setup path).
 054726   wire        line_e    = line_pend ? line_wr : line;
 054726   wire        lvl_e     = line_pend ? line_wr : coder_lvl;   // coder level as the model sees it (bench only)
 104851   wire        line_n    = (do_ins && tx_raw) ? line_e :
        `ifdef BUG_NRZI_INVERT
                                  (tx_emit ? ((tx_mode_e == 2'd2) ? (tx_bit ? ~line_e : line_e) : tx_bit) : line_e);   // planted bug: toggles on 1
        `else
 104205                           (tx_emit ? ((tx_mode_e == 2'd2) ? (tx_bit ? line_e : ~line_e) : tx_bit) : line_e);
        `endif
~000559   wire [16:0] tgt_n     = {1'b0, clkdiv} + {16'd0, stretch_n};
~000421   wire [16:0] half_at   = (tgt_n + 17'd1) >> 1;
 008265   wire        half_n    = (div_n >= half_at);
        `ifdef BUG_MANCH_PHASE
          wire        lvl_n     = ((tx_mode_e == 2'd3) && mact_n) ? (half_n ? ~cur_n : cur_n) : line_n;   // planted bug: halves swapped
        `else
~105016   wire        lvl_n     = ((tx_mode_e == 2'd3) && mact_n) ? (half_n ? cur_n : ~cur_n) : line_n;
        `endif
 033690   wire [2:0]  trun_inc  = (trun == 3'd7) ? 3'd7 : trun + 3'd1;
        
          // deserializer
 000240   wire        rx_takes  = do_ins && rx_take;
 104284   wire [15:0] r_base    = rx_takes ? (rbuf >> rx_take_n) : rbuf;
 104284   wire [4:0]  rc_base   = rx_takes ? (rcnt - rx_take_n) : rcnt;
        `ifdef BUG_DESTUFF_KEEP
          wire        r_app     = rx_sample && (rc_base < 5'd16);                    // planted bug: stuff bit kept
        `else
 002744   wire        r_app     = rx_sample && !r_stuff && (rc_base < 5'd16);
        `endif
 025283   wire [2:0]  rrun_inc  = (rrun == 3'd7) ? 3'd7 : rrun + 3'd1;
        
          // effective pin outputs: the coder owns OUT_BASE (and OUT_BASE+1 for a differential pair)
 000032   wire [15:0] cm0 = 16'd1 << out_base;
~000110   wire [15:0] cm1 = tx_diff_e ? (16'd1 << (out_base + 4'd1)) : 16'd0;
          // the coder owns its pins from its first bit until a raw pin write (so SET can make USB SE0 or J)
 044555   assign pins_out = (tx_on && coder_own) ? ((pins_out_r & ~(cm0 | cm1)) | (coder_lvl ? cm0 : cm1)) : pins_out_r;
        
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
 008030   wire en_ins = !rst_n || restart || ev_fire || tick;                 // instruction registers
 000950   wire en_tmr = !rst_n || restart || enable;                          // timer, divider
 007472   wire en_crc = !rst_n || restart || tick || crc_load || crc_busy;    // CRC unit
 000179   wire en_txc = !rst_n || restart || ev_fire || tx_on || line_pend || (coder_lvl != line);   // TX coder
 000196   wire en_rxc = !rst_n || restart || ev_fire || rx_code;              // RX decoder
 000779   wire en_buf = !rst_n || (HAS_PBUF && (restart || bmoved || bmoved2 || (exec && (op == OP_MEM)))); // packet buffer pointer
 049088   wire gclk_ins, gclk_tmr, gclk_crc, gclk_txc, gclk_rxc, gclk_buf;
          pemu_cg u_cg_ins (.clk(clk), .en(en_ins), .gclk(gclk_ins));
          pemu_cg u_cg_tmr (.clk(clk), .en(en_tmr), .gclk(gclk_tmr));
          pemu_cg u_cg_crc (.clk(clk), .en(en_crc), .gclk(gclk_crc));
          pemu_cg u_cg_txc (.clk(clk), .en(en_txc), .gclk(gclk_txc));
          pemu_cg u_cg_rxc (.clk(clk), .en(en_rxc), .gclk(gclk_rxc));
          pemu_cg u_cg_buf (.clk(clk), .en(en_buf), .gclk(gclk_buf));
        
          // always clocked: four 1-bit flags
 054779   always @(posedge clk) begin
 000130     if (!rst_n) begin
 000130       ev_last   <= 1'b0;
 000130       ev_arm    <= 1'b0;
 000130       line_pend <= 1'b0;
 000130       rx_lvl    <= 1'b0;
 000200     end else if (restart) begin
 000200       ev_last   <= pins_in[ev_pin];
 000200       ev_arm    <= 1'b1;
 000200       line_pend <= 1'b0;
 000200       rx_lvl    <= rx_s;
 054313     end else if (ev_fire) begin
 000136       ev_last   <= pins_in[ev_pin];
        `ifndef BUG_EVENT_NO_ONESHOT
 000136       ev_arm    <= 1'b0;          // one-shot: the vector code re-arms with SET EVENT, 1
        `endif
 000136       line_pend <= 1'b0;
 000136       rx_lvl    <= rx_s;
 054313     end else begin
 054313       ev_last   <= pins_in[ev_pin];
 054313       rx_lvl    <= rx_s;
 054313       line_pend <= do_ins && tx_raw;
 054234       if (do_ins && tx_raw) line_wr <= nx_pout[out_base];   // OUT_BASE may change in the next clock
 054159       if (do_ins && ev_arm_wr) ev_arm <= ev_arm_val;
            end
          end
        
          // instruction registers: change only on reset, restart, an event or a tick
~026219   always @(posedge gclk_ins) if (`PEMU_CG_ON(en_ins)) begin
 000130     if (!rst_n) begin
 000130       pc          <= 6'd0;
 000130       x           <= 16'd0;
 000130       y           <= 16'd0;
 000130       osr         <= 16'd0;
 000130       osr_cnt     <= 5'd16;
 000130       isr         <= 16'd0;
 000130       isr_cnt     <= 5'd0;
 000130       dly         <= 3'd0;
 000130       last_pins   <= 16'd0;
 000130       irq_waiting <= 1'b0;
 000130       stall_q     <= 1'b0;
 000130       pins_out_r  <= 16'd0;
 000130       pins_dir    <= 16'd0;
 000200     end else if (restart) begin
 000200       pc          <= start_pc;
 000200       x           <= 16'd0;
 000200       y           <= 16'd0;
 000200       osr         <= 16'd0;
 000200       osr_cnt     <= 5'd16;
 000200       isr         <= 16'd0;
 000200       isr_cnt     <= 5'd0;
 000200       dly         <= 3'd0;
 000200       last_pins   <= pins_in;
 000200       irq_waiting <= 1'b0;
 000200       stall_q     <= 1'b0;
 000200       pins_dir    <= own;
 000136     end else if (ev_fire) begin
              // pin-event vector: resynchronise to the vector, like a restart that keeps the data
 000136       pc          <= ev_pc;
 000136       isr         <= 16'd0;
 000136       isr_cnt     <= 5'd0;
 000136       dly         <= 3'd0;
 000136       irq_waiting <= 1'b0;
 000136       stall_q     <= 1'b0;
 000136       last_pins   <= pins_in;
~025753     end else if (tick) begin
 025753       last_pins <= pins_in;
 020003       if (dly != 3'd0) begin
 005750         dly <= dly - 3'd1;
 020003       end else begin
        `ifdef BUG_SIDE_ONLY_ON_DONE
                if (done) pins_out_r <= nx_pout;                               // planted bug: side-set lost while stalled
        `else
 020003         pins_out_r  <= nx_pout;
        `endif
 020003         irq_waiting <= nx_irq_waiting;
 020003         stall_q     <= !done;
 010438         if (!done) pins_dir <= side_pdir;          // side-set directions apply while stalled too
 010438         if (done) begin
 009565           pc       <= nx_pc;
 009565           x        <= nx_x;
 009565           y        <= nx_y;
 009565           osr      <= nx_osr;
 009565           osr_cnt  <= nx_osr_cnt;
 009565           isr      <= nx_isr;
 009565           isr_cnt  <= nx_isr_cnt;
 009565           pins_dir <= nx_pdir;
        `ifdef BUG_DELAY_EXTRA
                  dly      <= (dly_field != 3'd0) ? dly_field + 3'd1 : 3'd0;  // planted bug: one tick too long
        `else
 009565           dly      <= dly_field;
        `endif
                end
              end
            end
          end
        
          // timer (counts clocks while enabled) and tick divider
~049088   always @(posedge gclk_tmr) if (`PEMU_CG_ON(en_tmr)) begin
 000130     if (!rst_n) begin
 000130       timer   <= 16'd0;
 000130       div_cnt <= 17'd0;
 000130       fracc   <= 4'd0;
 000130       stretch <= 1'b0;
 000200     end else if (restart) begin
 000200       timer   <= 16'd0;
 000200       div_cnt <= div_n;         // = CLKDIV: first instruction runs on the next clock
 000200       fracc   <= 4'd0;
 000200       stretch <= 1'b0;
 048622     end else if (ev_fire) begin
~000136       if (timer != 16'hFFFF) timer <= timer + 16'd1;
 000136       div_cnt <= div_n;         // CLKDIV (next clock), or mid-bit with clock recovery
 048622     end else begin
 048622       div_cnt <= div_n;
 048622       stretch <= stretch_n;
 025753       if (tick) fracc <= frac_sum[3:0];
~048622       if (enable) begin
 000097         if (mark)                   timer <= 16'd1;     // timer = clocks elapsed since MARK
~048525         else if (timer != 16'hFFFF) timer <= timer + 16'd1;
              end
            end
          end
        
          // CRC unit
~027150   always @(posedge gclk_crc) if (`PEMU_CG_ON(en_crc)) begin
 000130     if (!rst_n) begin
 000130       crc     <= 32'd0;
 000130       crc_buf <= 16'd0;
 000130       crc_n   <= 5'd0;
 000200     end else if (restart) begin
 000200       crc_buf <= 16'd0;
 000200       crc_n   <= 5'd0;
 026733     end else if (ev_fire) begin
 000060       if (crc_busy) begin
 000027         crc     <= crc_step;
 000027         crc_buf <= crc_buf >> 1;
 000027         crc_n   <= crc_n - 5'd1;
              end
 026733     end else begin
 000424       if (crc_load) begin
 000424         crc_buf <= crc_load_bits;
 000424         crc_n   <= crc_load_n;
 022751       end else if (crc_busy) begin
 003558         crc     <= crc_step;
 003558         crc_buf <= crc_buf >> 1;
 003558         crc_n   <= crc_n - 5'd1;
              end
 018290       if (tick && (dly == 3'd0) && done && !crc_load && !crc_busy) crc <= nx_crc;
            end
          end
        
          // TX line coder (serializer)
~034035   always @(posedge gclk_txc) if (`PEMU_CG_ON(en_txc)) begin
 000130     if (!rst_n) begin
 000130       coder_own <= 1'b0;
 000130       cbuf      <= 16'd0;
 000130       ccnt      <= 5'd0;
 000130       cur       <= 1'b0;
 000130       mact      <= 1'b0;
 000130       line      <= 1'b0;
 000130       trun      <= 3'd0;
 000130       tlast     <= 1'b0;
 000130       coder_lvl <= 1'b0;
 000200     end else if (restart) begin
 000200       coder_own <= 1'b0;
 000200       cbuf      <= 16'd0;
 000200       ccnt      <= 5'd0;
 000200       mact      <= 1'b0;
 000200       cur       <= 1'b0;
 000200       line      <= pins_out_r[out_base];
 000200       coder_lvl <= pins_out_r[out_base];
 000200       trun      <= 3'd0;
 000200       tlast     <= 1'b0;
 033569     end else if (ev_fire) begin
 000136       cbuf      <= 16'd0;         // both line coders restart
 000136       ccnt      <= 5'd0;
 000136       mact      <= 1'b0;
 000136       coder_own <= 1'b0;
 000136       line      <= line_e;
 000136       coder_lvl <= line_e;
 000136       trun      <= 3'd0;
 000136       tlast     <= 1'b0;
 033569     end else begin
 000079       if (do_ins && tx_raw) coder_own <= 1'b0;
 032973       else if (tx_emit)     coder_own <= 1'b1;
 033569       cbuf      <= cbuf_n;
 033569       ccnt      <= ccnt_n;
 033569       mact      <= mact_n;
 033569       cur       <= cur_n;
 033569       line      <= line_n;
 033569       coder_lvl <= lvl_n;
 000079       if (do_ins && tx_raw) begin
 000079         trun  <= 3'd0;
 000079         tlast <= 1'b0;
 032973       end else if (tx_emit) begin
 000517         trun  <= ((tx_bit == tlast) && (trun != 3'd0)) ? trun_inc : 3'd1;
 000517         tlast <= tx_bit;
              end
            end
          end
        
          // RX line coder (deserializer)
~032868   always @(posedge gclk_rxc) if (`PEMU_CG_ON(en_rxc)) begin
 000130     if (!rst_n) begin
 000130       rbuf  <= 16'd0;
 000130       rcnt  <= 5'd0;
 000130       rprev <= 1'b0;
 000130       rrun  <= 3'd0;
 000130       rlast <= 1'b0;
 000200     end else if (restart) begin
 000200       rbuf  <= 16'd0;
 000200       rcnt  <= 5'd0;
 000200       rprev <= rx_s;
 000200       rrun  <= 3'd0;
 000200       rlast <= 1'b0;
 032402     end else if (ev_fire) begin
 000136       rbuf  <= (manch_rx && rx_sample) ? {15'd0, rx_s} : 16'd0;   // Manchester: the edge is the first bit
 000136       rcnt  <= (manch_rx && rx_sample) ? 5'd1 : 5'd0;
 000136       rprev <= rx_lvl;        // level before the edge, for NRZI decoding of the first bit
 000136       rrun  <= 3'd0;
 000136       rlast <= 1'b0;
 032402     end else begin
 032402       rbuf <= r_app ? (r_base | ({15'd0, rx_d} << rc_base)) : r_base;
              // end of a Manchester frame: a word in progress (bits waiting, or bits already in the ISR) is
              // completed with zeros (the bits above rcnt are 0)
 032402       rcnt <= r_app ? (rc_base + 5'd1) : ((rx_lost && ((rc_base != 5'd0) || (isr_cnt != 5'd0))) ? 5'd16 : rc_base);
 009752       if (rx_sample) begin
 009752         rprev <= rx_s;
 009752         rlast <= rx_d;
 009752         rrun  <= manch_rx ? 3'd0 : (((rx_d == rlast) && (rrun != 3'd0)) ? rrun_inc : 3'd1);
 020819       end else if (manch_rx && rx_code && tick) begin
 001831         rrun  <= rrun_inc;    // Manchester receive: a bit time without a mid-bit edge
              end
            end
          end
        
          // packet buffer pointer: clocked only around MEM instructions
~005367   always @(posedge gclk_buf) if (`PEMU_CG_ON(en_buf)) begin
 005037     if (!rst_n || restart) begin
 000330       bptr    <= 6'd0;
 000330       bmoved  <= 1'b1;
 000330       bmoved2 <= 1'b1;
 000330       buf_act <= 1'b0;
 005037     end else begin
 005037       bmoved2 <= bmoved;
 000452       if (mem_ins && (arg[7:6] == 2'd2)) bptr <= arg[5:0];
 003630       else if (mem_ins && !arg[7])       bptr <= bptr + 6'd1;     // read and write step the pointer
 005037       bmoved <= mem_ins && (arg[7:6] != 2'd3);
 003992       if (HAS_PBUF && exec && (op == OP_MEM)) buf_act <= 1'b1;                // asked for on the first try
            end
          end
        `undef PEMU_CG_ON
        
        endmodule
        
