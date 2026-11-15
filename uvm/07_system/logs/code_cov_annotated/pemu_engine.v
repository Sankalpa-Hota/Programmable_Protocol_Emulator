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
 2841128     input  wire        clk,
~000080     input  wire        rst_n,
        
            // control from the host
 000029     input  wire        enable,
 000029     input  wire        restart,
 000029     input  wire        fifo_clear,
        
            // configuration
~000012     input  wire [15:0] clkdiv,
~000008     input  wire [3:0]  clkfrac,      // fractional divider: average tick period = CLKDIV + 1 + CLKFRAC/16 clocks
 000081     input  wire [5:0]  wrap_top,
~000011     input  wire [5:0]  wrap_bot,
~000001     input  wire [5:0]  start_pc,
~000010     input  wire [3:0]  out_base,
~000001     input  wire [4:0]  out_count,
%000000     input  wire        out_phase,    // pins change half a tick after the instruction (bit boundary with RX_SYNC)
~000007     input  wire [3:0]  set_base,
~000006     input  wire [2:0]  set_count,
~000002     input  wire [3:0]  side_base,
~000004     input  wire [1:0]  side_count,
~000001     input  wire        side_dir,     // 1: side-set drives pin directions (open-drain clocks)
~000011     input  wire [3:0]  in_base,
~000004     input  wire [3:0]  jmp_pin,
~000012     input  wire [13:0] shiftcfg,
~000003     input  wire [31:0] poly,
~000007     input  wire [15:0] own,          // owned pins: they become outputs on restart
~000005     input  wire        ev_en,        // pin-event vector: when pin ev_pin changes to level ev_pol,
~000005     input  wire        ev_pol,       //   the engine jumps to ev_pc from any state (waits, delays,
~000005     input  wire [3:0]  ev_pin,       //   stalls), dropping partial ISR bits; registers, OSR and
~000004     input  wire [5:0]  ev_pc,        //   FIFOs are kept; one-shot, re-armed by SET EVENT, 1
            // line coder (SETCFG[15:7])
~000009     input  wire [1:0]  tx_mode,      // 0 off (OUT PINS writes pins), 1 serial, 2 NRZI, 3 Manchester
~000005     input  wire        tx_diff,      // also drive pin OUT_BASE+1 with the complement
~000003     input  wire [2:0]  stuff_n,      // 0 off, else bit stuffing after N bits (TX) / destuffing (RX)
%000000     input  wire        stuff_any,    // 1: N equal bits (CAN rule), 0: N ones (USB rule)
~000004     input  wire        rx_sync,      // re-align the divider to mid-bit on transitions of IN_BASE
~000004     input  wire        rx_code,      // IN PINS reads the RX deserializer
%000000     input  wire        rx_nrzi,      // NRZI-decode received bits (also implied by tx_mode = 2)
        
            // program memory (synchronous read: instr is the word at the fetch_pc of the previous clock)
 003174     output wire [5:0]  fetch_pc,
 043413     output wire        fetch_en,     // the PC can change at the next edge: read the program memory
 002444     input  wire [15:0] instr,
 003174     output wire [5:0]  dbg_pc,
        
            // pins
~178624     input  wire [15:0] pins_in,
~001888     output wire [15:0] pins_out,
~000222     output wire [15:0] pins_dir,
        
            // shared IRQ flags
~000032     input  wire [7:0]  irq_in,
~000008     output reg  [7:0]  irq_set,
~000001     output reg  [7:0]  irq_clr,
        
            // host side of the FIFOs
 000123     input  wire        tx_push,
 015144     input  wire [15:0] tx_wdata,
 000012     output wire        tx_full,
 000121     input  wire        rx_pop,
 000041     output wire [15:0] rx_rdata,
 000144     output wire        rx_empty,
        
            // packet buffer: the program memory of the partner engine, lent while that engine is stopped
 000225     output wire [5:0]  buf_addr,     // word address (the pointer)
 000304     output wire        buf_we,       // MEM WRITE completes this clock
 000290     output wire [15:0] buf_wdata,
~000005     output reg         buf_act,      // a MEM instruction ran since restart: ask for the partner's memory
 000567     output wire        buf_rd,       // the pointer moved: the lent memory must read the new word
 000380     input  wire        buf_ok,       // the partner's memory takes buf_addr / buf_we this clock
 000380     input  wire        buf_rvalid,   // buf_q (the top level's capture of the partner's memory output) is
                                             //   the word at buf_addr if the pointer has not moved for two clocks
 000109     input  wire [15:0] buf_q,
        
            // debug / status
 000630     output wire [15:0] dbg_x,
~000182     output wire [31:0] dbg_crc,
 000827     output wire        stalled,
 001881     output wire        dly_pending
        );
        
          // optional units: a unit left out sees a constant configuration and is pruned by synthesis
~000080   wire [1:0]  tx_mode_e = (HAS_LINE_CODER || (tx_mode == 2'd0)) ? tx_mode : 2'd1;
~000080   wire [2:0]  stuff_n_e = HAS_LINE_CODER ? stuff_n : 3'd0;
~000080   wire        rx_nrzi_e = HAS_LINE_CODER ? rx_nrzi : 1'b0;
~000080   wire        tx_diff_e = HAS_LINE_CODER ? tx_diff : 1'b0;
~000080   wire [31:0] poly_e    = HAS_CRC ? poly : 32'd0;
        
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
        
~000012   wire       out_right  = shiftcfg[0];
~000010   wire       in_right   = shiftcfg[1];
~000005   wire       autopull   = shiftcfg[2];
~000002   wire       autopush   = shiftcfg[3];
~000777   wire [4:0] pull_th    = (shiftcfg[7:4] == 4'd0) ? 5'd16 : {1'b0, shiftcfg[7:4]};
~000823   wire [4:0] push_th    = (shiftcfg[11:8] == 4'd0) ? 5'd16 : {1'b0, shiftcfg[11:8]};
~000002   wire       crc_on_out = HAS_CRC && shiftcfg[12];
~000001   wire       crc_on_in  = HAS_CRC && shiftcfg[13];
        
 002444   wire [3:0] op   = instr[15:12];
 001450   wire [2:0] ds   = instr[11:9];
 002198   wire [8:0] arg  = instr[8:0];
 002273   wire [4:0] nbit = {1'b0, arg[3:0]} + 5'd1;   // 1..16 for IN / OUT
          // nbit ones (bit k set when arg[3:0] >= k): decoded from the field, no adder in front
~002341   reg  [15:0] nmask;
          integer     nk;
 001280   always @* for (nk = 0; nk < 16; nk = nk + 1) nmask[nk] = (arg[3:0] >= nk);
        
          // ------------------------------------------------------------------
          // state
          // ------------------------------------------------------------------
 003174   reg [5:0]  pc;
 000630   reg [15:0] x;
 000092   reg [15:0] y;
 000511   reg [15:0] osr;
 000550   reg [4:0]  osr_cnt;
 000290   reg [15:0] isr;
 000379   reg [4:0]  isr_cnt;
 004591   reg [2:0]  dly;
~196677   reg [16:0] div_cnt;              // 17 bits: a stretched period of the largest divider still fits
 003343   reg [3:0]  fracc;                // fractional divider accumulator
 001863   reg        stretch;              // this tick period is one clock longer
 000007   reg        coder_own;            // the line coder drives its pins (until a raw pin write)
 252422   reg [15:0] timer;
~000182   reg [31:0] crc;
 000112   reg [15:0] crc_buf;
 000336   reg [4:0]  crc_n;
~011548   reg [15:0] last_pins;
%000000   reg        irq_waiting;
 000827   reg        stall_q;
 004458   reg        ev_last;              // event pin level at the previous clock
 000041   reg        ev_arm;               // event vector armed (one-shot)
~000101   reg [15:0] pins_out_r;           // pin values written by instructions and side-set
~000222   reg [15:0] pins_dir_r;           // pin directions written by instructions and side-set
%000000   reg [15:0] po_q, pd_q;           // pin values and directions as driven, with OUT_PHASE
 000225   reg [5:0]  bptr;                 // packet buffer pointer
 000567   reg        bmoved;               // the pointer changed at the last clock edge: buf_q is not yet its word
 000567   reg        bmoved2;              // ... or at the edge before (the top level captures the word one clock later)
          // TX line coder: serializer
 000621   reg [15:0] cbuf;                 // bits waiting, next bit in bit 0
 001312   reg [4:0]  ccnt;
 000624   reg        cur;                  // bit being sent (Manchester)
 000007   reg        mact;                 // a coded bit period is in progress
 000665   reg        line;                 // line level (NRZI state / idle level)
 000720   reg [2:0]  trun;                 // run length of equal transmitted bits
 000624   reg        tlast;
 001884   reg        coder_lvl;            // registered coder output
 000019   reg        line_pend;            // a raw pin write just set the line: its level is pins_out_r[ob_q]
~000005   reg  [3:0] ob_q;                 // OUT_BASE of that raw write (OUT_BASE may change in the next clock)
          // RX line coder: deserializer
 000328   reg [15:0] rbuf;                 // received bits, first in bit 0
 002680   reg [4:0]  rcnt;
 001139   reg        rprev;                // previous sample (NRZI decode)
 000256   reg [2:0]  rrun;
 001077   reg        rlast;
 004538   reg        rx_lvl;               // IN_BASE level at the previous clock (clock recovery)
        
          assign dbg_pc      = pc;
          assign dbg_x       = x;
          assign dbg_crc     = crc;
          assign stalled     = stall_q;
          assign dly_pending = (dly != 3'd0);
        
 000075   wire crc_busy = (crc_n != 5'd0);
        
          // ------------------------------------------------------------------
          // FIFOs
          // ------------------------------------------------------------------
 000046   wire [15:0] tx_head;
 000170   wire        tx_empty;
 000008   wire        rx_full;
 000123   reg         tx_pop_eng;
 000121   reg         rx_push_eng;
 000048   reg  [15:0] rx_wdata_eng;
        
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
 2584903   function [15:0] rev16;
            input [15:0] v;
 2584903     integer k;
 2584903     begin
 41358448       for (k = 0; k < 16; k = k + 1) rev16[k] = v[15-k];
            end
          endfunction
        
          // n ones from bit 0 up (all ones for n >= 16), as a thermometer code: bit k is (n > k).
          // Sixteen small comparators instead of a shifter and a subtractor.
 215797   function [15:0] lowmask;
            input [4:0] n;
 215797     integer k;
 215797     begin
 3452752       for (k = 0; k < 16; k = k + 1) lowmask[k] = (n > k);
            end
          endfunction
        
          // rotate left: the upper half of {v, v} shifted left (no 16 - s subtractor)
 431594   function [15:0] rotl16;
            input [15:0] v;
            input [3:0]  s;
 431594     reg   [31:0] d;
 431594     begin
 431594       d      = {v, v} << s;
 431594       rotl16 = d[31:16];
            end
          endfunction
        
          // write the low n bits of val into vec starting at position base (wrapping):
          // rotate the value and a mask of n ones by base, then merge
 215797   function [15:0] put_bits;
            input [15:0] vec;
            input [15:0] val;
            input [3:0]  base;
            input [4:0]  n;
 215797     reg   [15:0] m;
 215797     begin
 215797       m        = rotl16(lowmask(n), base);
 215797       put_bits = (vec & ~m) | (rotl16(val, base) & m);
            end
          endfunction
        
          // pins rotated so that bit 0 is pin in_base
~178624   wire [31:0] pins_dbl = {pins_in, pins_in};
 148949   wire [15:0] pins_rot = pins_dbl[{1'b0, in_base} +: 16];
        
        `ifdef BUG_NO_PULL_JUSTIFY
          wire [15:0] pull_word = tx_head;                                       // planted bug: no justification
        `else
 2579436   wire [15:0] pull_word = out_right ? tx_head : (tx_head << (5'd16 - pull_th));
        `endif
        
          // ------------------------------------------------------------------
          // tick generation
          // ------------------------------------------------------------------
~001874   wire [16:0] tgt   = {1'b0, clkdiv} + {16'd0, stretch};   // last count of this tick period
 043292   wire tick  = enable && (div_cnt == tgt);
 003345   wire [4:0]  frac_sum  = {1'b0, fracc} + {1'b0, clkfrac};
 2841179   wire        stretch_n = restart ? 1'b0 : (tick ? frac_sum[4] : stretch);
        `ifdef BUG_EVENT_LEVEL
          wire ev_fire = enable && ev_en && ev_arm && (pins_in[ev_pin] == ev_pol);         // planted bug: level, not edge
        `else
 000019   wire ev_fire = enable && ev_en && ev_arm && (pins_in[ev_pin] == ev_pol) && (ev_last != ev_pol);
        `endif
 035290   wire exec  = tick && (dly == 3'd0) && !restart && !ev_fire;
        
          // ---------------- line coder (combinational part) ----------------
~000009   wire        tx_on     = (tx_mode_e != 2'd0);
        `ifdef BUG_STUFF_LATE
          wire        stuff_due = (stuff_n_e != 3'd0) && (trun == stuff_n_e + 3'd1) && (stuff_any || tlast);   // planted bug
        `else
 000006   wire        stuff_due = (stuff_n_e != 3'd0) && (trun == stuff_n_e) && (stuff_any || tlast);
        `endif
 002630   wire        tx_emit   = tick && tx_on && !restart && !ev_fire && ((ccnt != 5'd0) || stuff_due);
 002624   wire        tx_pop    = tx_emit && !stuff_due;
 192751   wire        tx_bit    = stuff_due ? ~tlast : cbuf[0];
 001312   wire [4:0]  c_base    = ccnt - {4'd0, tx_pop};
          // stall compares against n = arg + 1, with the arithmetic moved onto the registers so the
          // instruction field only meets one comparator
 000459   wire [5:0]  push_k    = {1'b0, push_th} - {1'b0, isr_cnt} - 6'd1;       // IN reaches push_th when arg >= push_k
 000778   wire        push_now  = push_k[5] || ({2'd0, arg[3:0]} >= push_k);
 000309   wire        ser_full  = c_base[4] || ({1'b0, arg[3:0]} >= (5'd16 - c_base));   // c_base + n > 16
 2838584   wire [15:0] b_base    = tx_pop ? (cbuf >> 1) : cbuf;
        
 004538   wire        rx_s      = pins_in[in_base];
~000006   wire        manch_rx  = (tx_mode_e == 2'd3);
 2707615   wire        rx_d      = manch_rx ? rx_s :                                // Manchester: the level after the mid-bit edge
 2649039                           (((tx_mode_e == 2'd2) || rx_nrzi_e) ? (rx_s == rprev) : rx_s);   // NRZI: no change = 1
 000016   wire        r_stuff   = !manch_rx && (stuff_n_e != 3'd0) && (rrun == stuff_n_e) && (stuff_any || rlast);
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
~000009   wire [16:0] rx_win    = {1'b0, clkdiv} - {3'd0, clkdiv[15:2]};
        `ifdef BUG_MANCH_RX_NO_WINDOW
          wire        rx_mid    = 1'b1;                                            // planted bug: boundary edges count too
        `else
 013955   wire        rx_mid    = !manch_rx || ev_fire || (rrun != 3'd0) || (div_cnt >= rx_win);
        `endif
 005100   wire        rx_resync = rx_sync && (rx_s != rx_lvl) && rx_mid;
~000780   wire [16:0] rx_reload = manch_rx ? 17'd0 : {2'b0, clkdiv[15:1]};       // Manchester: restart at the edge
 2707615   wire        rx_sample = manch_rx ? (rx_resync && rx_code && !restart)
 2707615                                    : (tick && rx_code && !restart && !ev_fire);
 000019   wire        rx_lost   = manch_rx && rx_code && (rrun >= 3'd2);           // two bit times without a mid-bit edge
        
          // side-set and delay split of the DS field
~000511   wire [2:0] side_val  = ds >> (3 - side_count);
~000080   wire [2:0] dly_mask  = 3'b111 >> side_count;
 000939   wire [2:0] dly_field = ds & dly_mask;
        
          // ------------------------------------------------------------------
          // CRC step (1 bit per clock, reflected form)
          // ------------------------------------------------------------------
          // CRC width follows the polynomial: in reflected form the top set bit of POLY is
          // bit (width - 1), so smearing it to the right gives the mask of used CRC bits.
          // crc_mask[i] = OR of poly_e[31:i], built as a chain (31 two-input ORs; POLY is configuration,
          // so the chain's depth does not matter).
~000003   wire [31:0] crc_mask;
          assign crc_mask[31] = poly_e[31];
          genvar gm;
          generate
            for (gm = 0; gm < 31; gm = gm + 1) begin : g_crc_mask
              assign crc_mask[gm] = crc_mask[gm + 1] | poly_e[gm];
            end
          endgenerate
~000195   wire [31:0] crc_step = ((crc >> 1) ^ (((crc[0] ^ crc_buf[0]) != 1'b0) ? poly_e : 32'd0)) & crc_mask;
        
          // ------------------------------------------------------------------
          // execute (combinational)
          // ------------------------------------------------------------------
 017890   reg        done;
 015175   reg [5:0]  nx_pc;
 000630   reg [15:0] nx_x, nx_y, nx_osr, nx_isr;
 000550   reg [4:0]  nx_osr_cnt, nx_isr_cnt;
~000222   reg [15:0] nx_pout, nx_pdir, side_pdir;
~000182   reg [31:0] nx_crc;
 000075   reg        crc_load;
 000041   reg [15:0] crc_load_bits;
~000066   reg [4:0]  crc_load_n;
 000001   reg        mark;
%000000   reg        nx_irq_waiting;
        
          // scratch values
 135403   reg [15:0] src_v;
 003499   reg [15:0] val;
 002524   reg [15:0] osr_s;
 001223   reg [4:0]  cnt_s;
 003524   reg [4:0]  cnt_sum;
 001119   reg [15:0] isr_s;
 000463   reg        need_crc;
 012794   reg        cond;
 001931   reg [3:0]  wpin;
 000393   reg [2:0]  mov_dst;
          // one shared pin-write unit for OUT / MOV / SET to pins or pin directions
~001635   reg [15:0] side_res;
          // shared shift datapath (OUT and IN never execute in the same tick)
 000525   reg [15:0] osr_in;               // OSR after an autopull refill (OUT)
~012907   reg [15:0] in_val;               // IN source bits, masked to n
~000994   reg [31:0] shl32;                // {16'b0, OSR or ISR} << n
~006365   reg [31:0] shr32;                // {0, OSR} or {IN bits, ISR} >> n
 000723   reg [15:0] wire_bits;            // OUT bits in the order they leave (CRC feed, serializer)
 000036   reg [15:0] push_raw;             // word to push, before right-justification
~000058   reg [4:0]  push_cnt;
          // line coder requests from the instruction being executed
 000172   reg        tx_app;               // OUT PINS appends bits to the serializer
 000091   reg [15:0] tx_app_bits;
~000156   reg [4:0]  tx_app_n;
 000019   reg        tx_raw;               // SET / MOV PINS wrote the coder pin directly
 000656   reg        rx_take;              // IN PINS takes bits from the deserializer
~000656   reg [4:0]  rx_take_n;
 000020   reg        ev_arm_wr;            // SET EVENT
 000020   reg        ev_arm_val;
 000645   reg        pw_en;
 000192   reg        pw_dir;
~000346   reg [15:0] pw_val;
 000599   reg [15:0] out_val;              // OUT value, for the pin-write unit
 135548   reg [15:0] mov_val;              // MOV value, for the pin-write unit
 000330   reg [3:0]  pw_base;
~000677   reg [4:0]  pw_n;
        
 2841208   always @* begin
 2841208     done           = 1'b0;
        `ifdef BUG_WRAP_IGNORED
            nx_pc          = pc + 6'd1;                                          // planted bug: no wrap
        `else
 2841208     nx_pc          = (pc == wrap_top) ? wrap_bot : pc + 6'd1;
        `endif
 2841208     nx_x           = x;
 2841208     nx_y           = y;
 2841208     nx_osr         = osr;
 2841208     nx_osr_cnt     = osr_cnt;
 2841208     nx_isr         = isr;
 2841208     nx_isr_cnt     = isr_cnt;
 2841208     nx_pout        = pins_out_r;
 2841208     nx_pdir        = pins_dir_r;
 2841208     side_pdir      = pins_dir_r;
 2841208     nx_crc         = crc;
 2841208     crc_load       = 1'b0;
 2841208     crc_load_bits  = 16'd0;
 2841208     crc_load_n     = 5'd0;
 2841208     mark           = 1'b0;
 2841208     nx_irq_waiting = irq_waiting;
 2841208     side_res       = 16'd0;
 2841208     tx_app         = 1'b0;
 2841208     tx_app_bits    = 16'd0;
 2841208     tx_app_n       = 5'd0;
 2841208     tx_raw         = 1'b0;
 2841208     rx_take        = 1'b0;
 2841208     rx_take_n      = 5'd0;
 2841208     ev_arm_wr      = 1'b0;
 2841208     ev_arm_val     = 1'b0;
 2841208     pw_en          = 1'b0;
 2841208     pw_dir         = 1'b0;
 2841208     pw_val         = 16'd0;
 2841208     pw_base        = 4'd0;
 2841208     pw_n           = 5'd0;
 2841208     irq_set        = 8'd0;
 2841208     irq_clr        = 8'd0;
 2841208     tx_pop_eng     = 1'b0;
 2841208     rx_push_eng    = 1'b0;
 2841208     rx_wdata_eng   = 16'd0;
 2841208     src_v          = 16'd0;
 2841208     val            = 16'd0;
 2841208     osr_s          = osr;
 2841208     cnt_s          = osr_cnt;
 2841208     cnt_sum        = 5'd0;
 2841208     isr_s          = isr;
 2841208     need_crc       = 1'b0;
 2841208     cond           = 1'b0;
 2841208     wpin           = 4'd0;
 2841208     mov_dst        = 3'd0;
        
            // common source selector for IN and MOV
 2841208     case ((op == OP_MOV) ? arg[2:0] : arg[8:6])
 2329617       3'd0: src_v = pins_rot;
 060816       3'd1: src_v = x;
 076491       3'd2: src_v = y;
 170225       3'd3: src_v = 16'd0;
 043796       3'd4: src_v = timer;
 147825       3'd5: src_v = crc[15:0];
 006172       3'd6: src_v = isr;
 006266       3'd7: src_v = osr;
            endcase
        
            // ---- shared datapath, computed once for the current instruction ----
 2841208     osr_in    = (autopull && (osr_cnt >= pull_th)) ? pull_word : osr;
 2841208     in_val    = ((rx_code && (arg[8:6] == 3'd0)) ? rbuf : src_v) & nmask;
            // shift by nbit = arg + 1 as a fixed 1-bit shift then a shift by arg: the shifter's
            // select lines come straight from the instruction field, not through an adder
 2841208     shl32     = {15'd0, (op == OP_OUT) ? osr_in : isr, 1'b0} << arg[3:0];
 2841208     shr32     = {1'b0, ((op == OP_OUT) ? {16'd0, osr_in} : {in_val, isr}) >> 1} >> arg[3:0];
 2841208     wire_bits = out_right ? (osr_in & nmask) : (rev16(osr_in) & nmask);
 2841208     out_val   = out_right ? (osr_in & nmask) : shl32[31:16];
 2841208     case (arg[5:4])
 028938       2'd1:    mov_val = ~src_v;
 014804       2'd3:    mov_val = (arg[2:0] == 3'd6) ? {11'd0, isr_cnt} : (arg[2:0] == 3'd7) ? {11'd0, osr_cnt} : src_v;
 005393       2'd2:    mov_val = rev16(src_v);
 2792073       default: mov_val = src_v;
            endcase
 2841208     push_raw  = 16'd0;
 2841208     push_cnt  = 5'd0;
        
 2626056     if (exec) begin
              // side-set is applied every time the instruction is tried
 215152       side_res = put_bits(side_dir ? pins_dir_r : pins_out_r, {13'd0, side_val}, side_base, {3'd0, side_count});
 213595       if (side_dir) side_pdir = side_res;
 213595       else          nx_pout   = side_res;
 215152       nx_pdir = side_pdir;
        
 215152       case (op)
                // ------------------------------------------------------------
 020518         OP_JMP: begin
 020518           done = 1'b1;
 020518           case (arg[8:6])
 018775             3'd0: cond = 1'b1;
 000442             3'd1: cond = (x == 16'd0);
        `ifdef BUG_XDEC_BEFORE_TEST
                    3'd2: begin cond = (x != 16'd1); nx_x = x - 16'd1; end   // planted bug: tests the decremented value
        `else
 001105             3'd2: begin cond = (x != 16'd0); nx_x = x - 16'd1; end
        `endif
 000012             3'd3: cond = (y == 16'd0);
 000164             3'd4: begin cond = (y != 16'd0); nx_y = y - 16'd1; end
%000000             3'd5: cond = (x != y);
 000020             3'd6: cond = pins_in[jmp_pin];
        `ifdef BUG_OSRE_COND
                    3'd7: cond = (osr_cnt <= pull_th);                          // planted bug: off by one
        `else
%000000             3'd7: cond = (osr_cnt < pull_th);
        `endif
                  endcase
 020039           if (cond) nx_pc = arg[5:0];
                end
        
                // ------------------------------------------------------------
 174343         OP_WAIT: begin
 174343           case (arg[7:6])
 000234             2'd0: begin
 000234               wpin = arg[3:0];
 000234               done = (pins_in[wpin] == arg[8]);
                    end
 010158             2'd1: begin
 010158               wpin = in_base + arg[3:0];
 010158               done = (pins_in[wpin] == arg[8]);
                    end
 000246             2'd2: begin
 000246               done = (irq_in[arg[2:0]] == arg[8]);
        `ifndef BUG_IRQ_WAIT_NO_CLEAR
 000245               if (done && arg[8]) irq_clr[arg[2:0]] = 1'b1;
        `endif
                    end
 163705             2'd3: begin
 163705               wpin = in_base + arg[3:0];
        `ifdef BUG_EDGE_AS_LEVEL
                      done = (pins_in[wpin] == arg[8]);                         // planted bug: level, not edge
        `else
 163705               done = (last_pins[wpin] != arg[8]) && (pins_in[wpin] == arg[8]);
        `endif
                    end
                  endcase
                end
        
                // ------------------------------------------------------------
 002379         OP_IN: begin
 002379           val = in_val;                                         // pins / X / Y / ... or decoded line bits
 002149           if (in_right) isr_s = shr32[15:0];                    // (isr >> n) | (val << (16 - n))
 000230           else          isr_s = shl32[15:0] | val;              // (isr << n) | val
~002379           cnt_sum = (({1'b0, isr_cnt} + {1'b0, nbit}) > 6'd16) ? 5'd16 : isr_cnt + nbit;
 002379           need_crc = crc_on_in || (arg[8:6] == 3'd5);
%000000           if (need_crc && crc_busy) begin
%000000             done = 1'b0;
 001158           end else if (rx_code && (arg[8:6] == 3'd0) && (rcnt <= {1'b0, arg[3:0]})) begin
 001158             done = 1'b0;                              // wait for enough decoded bits
        `ifndef BUG_AUTOPUSH_NO_STALL
 001172           end else if (autopush && push_now && rx_full) begin
 000049             done = 1'b0;
        `endif
 001172           end else begin
 001172             done = 1'b1;
 000656             if (rx_code && (arg[8:6] == 3'd0)) begin
 000656               rx_take   = 1'b1;
 000656               rx_take_n = nbit;
                    end
 001122             if (crc_on_in) begin
 000050               crc_load      = 1'b1;
 000050               crc_load_bits = val;
 000050               crc_load_n    = nbit;
                    end
 001137             if (autopush && push_now) begin
 000035               rx_push_eng  = 1'b1;
 000035               push_raw     = isr_s;
 000035               push_cnt     = cnt_sum;
 000035               nx_isr       = 16'd0;
 000035               nx_isr_cnt   = 5'd0;
 001137             end else begin
 001137               nx_isr     = isr_s;
 001137               nx_isr_cnt = cnt_sum;
                    end
                  end
                end
        
                // ------------------------------------------------------------
 004931         OP_OUT: begin
 003012           if (autopull && (osr_cnt >= pull_th)) cnt_s = 5'd0;
 003265           if (out_right) begin
 003265             val   = osr_in & nmask;
 003265             osr_s = shr32[15:0];                                // osr >> n
 001666           end else begin
 001666             val   = shl32[31:16];                               // osr >> (16 - n)
 001666             osr_s = shl32[15:0];                                // osr << n
                  end
 004931           cnt_sum  = (({1'b0, cnt_s} + {1'b0, nbit}) > 6'd16) ? 5'd16 : cnt_s + nbit;
 004931           need_crc = crc_on_out || (arg[8:6] == 3'd7);
 001798           if (autopull && (osr_cnt >= pull_th) && tx_empty) begin
 001798             done = 1'b0;
%000000           end else if (need_crc && crc_busy) begin
%000000             done = 1'b0;
 001957           end else if (tx_on && (arg[8:6] == 3'd0) && ser_full) begin
 001957             done = 1'b0;                              // serializer full
 001176           end else begin
 001176             done = 1'b1;
 001137             if (autopull && (osr_cnt >= pull_th)) tx_pop_eng = 1'b1;
 001176             nx_osr     = osr_s;
 001176             nx_osr_cnt = cnt_sum;
 001151             if (need_crc) begin
 000025               crc_load      = 1'b1;
        `ifdef BUG_CRC_MSB_ORDER
                      crc_load_bits = val;                                       // planted bug: wrong bit order for MSB-first
        `else
 000025               crc_load_bits = wire_bits;
        `endif
 000025               crc_load_n    = nbit;
                    end
 001176             case (arg[8:6])
 000476               3'd0: begin
 000304                 if (tx_on) begin                      // bits go to the line coder, in wire order
 000172                   tx_app      = 1'b1;
 000172                   tx_app_bits = wire_bits;
 000172                   tx_app_n    = nbit;
                        end
                      end
 000446               3'd1: nx_x = val;
%000000               3'd2: nx_y = val;
 000035               3'd5: nx_pc = val[5:0];
%000000               3'd6: begin nx_isr = val; nx_isr_cnt = nbit; end
 000219               default: ;
                    endcase
                  end
                end
        
                // ------------------------------------------------------------
 010775         OP_PP: begin
 010689           if (!arg[8]) begin
                    // PUSH
%000000             if (arg[7] && (isr_cnt < push_th)) begin
%000000               done = 1'b1;
~000086             end else if (rx_full) begin
%000000               done = !arg[6];
%000000               if (done) begin
%000000                 nx_isr     = 16'd0;
%000000                 nx_isr_cnt = 5'd0;
                      end
 000086             end else begin
 000086               done         = 1'b1;
 000086               rx_push_eng  = 1'b1;
 000086               push_raw     = isr;
 000086               push_cnt     = isr_cnt;
 000086               nx_isr       = 16'd0;
 000086               nx_isr_cnt   = 5'd0;
                    end
 010689           end else begin
                    // PULL
%000000             if (arg[7] && (osr_cnt < pull_th)) begin
%000000               done = 1'b1;
 010605             end else if (tx_empty) begin
 010605               done = !arg[6];
 010600               if (done) begin
 000005                 nx_osr     = x;           // filler from X; the OSR stays marked empty, so a program
 000005                 nx_osr_cnt = 5'd16;       // can tell an underrun (jmp !osre, pull ifempty)
                      end
 000084             end else begin
 000084               done       = 1'b1;
 000084               tx_pop_eng = 1'b1;
 000084               nx_osr     = pull_word;
 000084               nx_osr_cnt = 5'd0;
                    end
                  end
                end
        
                // ------------------------------------------------------------
 000485         OP_MOV: begin
 000485           case (arg[5:4])
 000012             2'd1:    val = ~src_v;
 000012             2'd3:    val = (arg[2:0] == 3'd6) ? {11'd0, isr_cnt} :          // %isr: bits in ISR
~000006                            (arg[2:0] == 3'd7) ? {11'd0, osr_cnt} : src_v;   // %osr: bits shifted out of OSR
 000074             2'd2:    val = rev16(src_v);
 000387             default: val = src_v;
                  endcase
 000485           mov_dst  = arg[8:6];
 000485           need_crc = (arg[2:0] == 3'd5) || (mov_dst == 3'd3);
%000000           if (need_crc && crc_busy) begin
%000000             done = 1'b0;
~000485           end else if (tx_on && (mov_dst == 3'd0) && ((ccnt != 5'd0) || stuff_due)) begin
%000000             done = 1'b0;                              // raw pin write waits for the coder to drain
 000485           end else begin
~000485             if (tx_on && (mov_dst == 3'd0)) tx_raw = 1'b1;
 000485             done = 1'b1;
 000485             case (mov_dst)
 000019               3'd1: nx_x = val;
 000013               3'd2: nx_y = val;
 000009               3'd3: nx_crc = {((arg[5:4] == 2'd1) ? 16'hFFFF : 16'h0000), val} & crc_mask;
%000000               3'd5: nx_pc = val[5:0];
 000022               3'd6: begin nx_isr = val; nx_isr_cnt = 5'd0; end
 000349               3'd7: begin nx_osr = val; nx_osr_cnt = 5'd0; end
 000073               default: ;                              // PINS and PINDIRS: the pin-write unit
                    endcase
                  end
                end
        
                // ------------------------------------------------------------
 000008         OP_IRQ: begin
 000008           case (arg[7:6])
 000008             2'd0: begin done = 1'b1; irq_set[arg[2:0]] = 1'b1; end
%000000             2'd1: begin done = 1'b1; irq_clr[arg[2:0]] = 1'b1; end
%000000             2'd2: begin
%000000               if (!irq_waiting) begin
%000000                 irq_set[arg[2:0]] = 1'b1;
%000000                 nx_irq_waiting    = 1'b1;
%000000               end else if (!irq_in[arg[2:0]]) begin
%000000                 done           = 1'b1;
%000000                 nx_irq_waiting = 1'b0;
                      end
                    end
%000000             default: done = 1'b1;
                  endcase
                end
        
                // ------------------------------------------------------------
 000255         OP_SET: begin
 000255           done = !(tx_on && (arg[8:6] == 3'd0) && ((ccnt != 5'd0) || stuff_due));   // raw write waits for the coder
 000255           case (arg[8:6])
 000185             3'd0: if (done) tx_raw = tx_on;
%000000             3'd1: nx_x = {10'd0, arg[5:0]};
%000000             3'd2: nx_y = {10'd0, arg[5:0]};
 000020             3'd3: begin ev_arm_wr = 1'b1; ev_arm_val = arg[0]; end
 000050             default: ;
                  endcase
                end
        
                // ------------------------------------------------------------
 000090         OP_LDI: begin
 000090           done = 1'b1;
 000065           if (arg[8]) nx_y = {8'd0, arg[7:0]};
 000065           else        nx_x = {8'd0, arg[7:0]};
                end
        
 000001         OP_MARK: begin
 000001           done = 1'b1;
 000001           mark = 1'b1;
                end
        
                // ------------------------------------------------------------
~000466         OP_MEM: if (!HAS_PBUF) done = 1'b1; else begin
 000466           case (arg[7:6])
 000143             2'd0: begin                                       // MEM READ: OSR = word at the pointer
        `ifdef BUG_MEM_READ_EARLY
                      done = buf_rvalid;                              // planted bug: ignores the memory's latency
        `else
 000143               done = buf_rvalid && !bmoved && !bmoved2;
        `endif
~000143               if (done) begin nx_osr = buf_q; nx_osr_cnt = 5'd0; end
                    end
 000304             2'd1: begin                                       // MEM WRITE: word at the pointer = ISR
 000304               done = buf_ok;
~000304               if (done) begin nx_isr = 16'd0; nx_isr_cnt = 5'd0; end
                    end
 000011             2'd2: done = 1'b1;                                // MEM SEEK n
 000008             default: begin done = 1'b1; nx_x = {10'd0, bptr}; end   // MEM TELL: X = pointer
                  endcase
                end
        
 000901         default: done = 1'b1;   // reserved opcodes act as NOP
              endcase
        
              // one shared right-justification shifter for autopush and PUSH
 215031       if (rx_push_eng) rx_wdata_eng = (in_right && (push_cnt != 5'd0)) ? (push_raw >> (5'd16 - push_cnt)) : push_raw;
        
              // pin writes are decoded beside done, gated only by the stalls that apply to them
 215152       case (op)
 004931         OP_OUT: if ((arg[8:6] == 3'd4) || ((arg[8:6] == 3'd0) && !tx_on)) begin
 000905           pw_en  = !(autopull && (osr_cnt >= pull_th) && tx_empty) && !(crc_on_out && crc_busy);
 000905           pw_dir = (arg[8:6] == 3'd4); pw_val = out_val; pw_base = out_base; pw_n = nbit;
                end
 000485         OP_MOV: if ((arg[8:6] == 3'd0) || (arg[8:6] == 3'd4)) begin
 000073           pw_en  = !((arg[2:0] == 3'd5) && crc_busy) && !((arg[8:6] == 3'd0) && tx_on && ((ccnt != 5'd0) || stuff_due));
 000073           pw_dir = (arg[8:6] == 3'd4); pw_val = mov_val; pw_base = out_base; pw_n = out_count;
                end
 000255         OP_SET: if ((arg[8:6] == 3'd0) || (arg[8:6] == 3'd4)) begin
 000235           pw_en  = !((arg[8:6] == 3'd0) && tx_on && ((ccnt != 5'd0) || stuff_due));
 000235           pw_dir = (arg[8:6] == 3'd4); pw_val = {10'd0, arg[5:0]}; pw_base = set_base; pw_n = {2'd0, set_count};
                end
 209481         default: ;
              endcase
        
              // the single shared pin-write unit (instruction writes win over side-set)
 214507       if (pw_en) begin
 000453         if (pw_dir) nx_pdir = put_bits(nx_pdir, pw_val, pw_base, pw_n);
 000453         else        nx_pout = put_bits(nx_pout, pw_val, pw_base, pw_n);
              end
            end
          end
        
          wire _unused_shr = &{shr32[31:16], 1'b0};    // only the low half of the right shift is used
        
          // Address for the synchronous program memory: the PC this engine will have after the
          // coming clock edge, so the memory output always holds the instruction at PC.
 2841179   assign fetch_pc = restart ? start_pc : (ev_fire ? ev_pc : ((exec && done) ? nx_pc : pc));
          // The PC changes only on reset, restart, an event or a tick, so the memory only needs a read
          // then; in other cycles its output still holds the instruction at PC. These signals are early
          // in the cycle (no instruction decode), so the read enable adds no delay to the critical paths.
          assign fetch_en = !rst_n || restart || ev_fire || tick;
        
          // ------------------------------------------------------------------
          // next-state helpers for the divider and the line coder
          // ------------------------------------------------------------------
 017890   wire        do_ins = exec && done;                       // an instruction completes this clock
        
          // packet buffer outputs (the pointer registers are a gated group below)
 000466   wire        mem_ins = HAS_PBUF && do_ins && (op == OP_MEM);
          assign buf_addr  = bptr;
          assign buf_we    = mem_ins && (arg[7:6] == 2'd1);
          assign buf_wdata = isr;
          assign buf_rd    = bmoved;
        
~2841179   wire [16:0] div_n = restart ? {1'b0, clkdiv} :
 2243428                       (!enable ? div_cnt :
 592653                       (rx_resync ? rx_reload :             // clock recovery
 592648                       (ev_fire ? tgt :
 374282                       ((div_cnt == tgt) ? 17'd0 : div_cnt + 17'd1))));
        
          // serializer
 000172   wire        tx_append = do_ins && tx_app;
 2841036   wire [15:0] cbuf_n    = tx_append ? (b_base | (tx_app_bits << c_base)) : b_base;
 2841036   wire [4:0]  ccnt_n    = tx_append ? (c_base + tx_app_n) : c_base;
 2841189   wire        mact_n    = (do_ins && tx_raw) ? 1'b0 : (tx_emit ? 1'b1 : ((tick && tx_on) ? 1'b0 : mact));
 2838578   wire        cur_n     = tx_emit ? tx_bit : cur;
          // A raw write sets the line to the written pin level. Taking it from pins_out_r one clock
          // later (line_e) keeps the pin-write unit out of the line-coder flops (slow-corner setup path).
 2841189   wire        line_e    = line_pend ? pins_out_r[ob_q] : line;
 2841189   wire        lvl_e     = line_pend ? pins_out_r[ob_q] : coder_lvl;   // coder level as the model sees it (bench only)
 2841189   wire        line_n    = (do_ins && tx_raw) ? line_e :
        `ifdef BUG_NRZI_INVERT
                                  (tx_emit ? ((tx_mode_e == 2'd2) ? (tx_bit ? ~line_e : line_e) : tx_bit) : line_e);   // planted bug: toggles on 1
        `else
 2838559                           (tx_emit ? ((tx_mode_e == 2'd2) ? (tx_bit ? line_e : ~line_e) : tx_bit) : line_e);
        `endif
~001874   wire [16:0] tgt_n     = {1'b0, clkdiv} + {16'd0, stretch_n};
~000503   wire [16:0] half_at   = (tgt_n + 17'd1) >> 1;
 043423   wire        half_n    = (div_n >= half_at);
        `ifdef BUG_MANCH_PHASE
          wire        lvl_n     = ((tx_mode_e == 2'd3) && mact_n) ? (half_n ? ~cur_n : cur_n) : line_n;   // planted bug: halves swapped
        `else
 2830920   wire        lvl_n     = ((tx_mode_e == 2'd3) && mact_n) ? (half_n ? cur_n : ~cur_n) : line_n;
        `endif
 190914   wire [2:0]  trun_inc  = (trun == 3'd7) ? 3'd7 : trun + 3'd1;
        
          // deserializer
 000656   wire        rx_takes  = do_ins && rx_take;
 2840552   wire [15:0] r_base    = rx_takes ? (rbuf >> rx_take_n) : rbuf;
 2840552   wire [4:0]  rc_base   = rx_takes ? (rcnt - rx_take_n) : rcnt;
        `ifdef BUG_DESTUFF_KEEP
          wire        r_app     = rx_sample && (rc_base < 5'd16);                    // planted bug: stuff bit kept
        `else
 005345   wire        r_app     = rx_sample && !r_stuff && (rc_base < 5'd16);
        `endif
 073593   wire [2:0]  rrun_inc  = (rrun == 3'd7) ? 3'd7 : rrun + 3'd1;
        
          // effective pin outputs: the coder owns OUT_BASE (and OUT_BASE+1 for a differential pair)
~000080   wire [15:0] cm0 = 16'd1 << out_base;
~000788   wire [15:0] cm1 = tx_diff_e ? (16'd1 << (out_base + 4'd1)) : 16'd0;
          // the coder owns its pins from its first bit until a raw pin write (so SET can make USB SE0 or J)
~372076   wire [15:0] pins_out_c = (tx_on && coder_own) ? ((pins_out_r & ~(cm0 | cm1)) | (coder_lvl ? cm0 : cm1)) : pins_out_r;
        
          // Output phase (OUT_PHASE). The pins take the new values only when the divider is half a tick past the
          // instruction. With RX_SYNC the ticks sit mid-bit, so this is the bit boundary of the received clock: a
          // receiver can answer in a bit slot (CAN ACK) from the slot's start. Off (the default), the registers are
          // not clocked and the pins follow the engine directly, as before.
        `ifdef BUG_OUT_PHASE_EVERY_CLOCK
          wire        ph_half  = 1'b1;                                         // planted bug: no half-tick wait
        `else
 043413   wire        ph_half  = (div_cnt == {2'b0, clkdiv[15:1]});
        `endif
 000080   wire        en_pin   = !rst_n || (out_phase && (!enable || restart || ph_half));
~390026   assign pins_out = out_phase ? po_q : pins_out_c;
~224031   assign pins_dir = out_phase ? pd_q : pins_dir_r;
        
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
 043413   wire en_ins = !rst_n || restart || ev_fire || tick;                 // instruction registers
 000138   wire en_tmr = !rst_n || restart || enable;                          // timer, divider
 043401   wire en_crc = !rst_n || restart || tick || crc_load || crc_busy;    // CRC unit
 000114   wire en_txc = !rst_n || restart || ev_fire || tx_on || line_pend || (coder_lvl != line);   // TX coder
 000114   wire en_rxc = !rst_n || restart || ev_fire || rx_code;              // RX decoder
 000575   wire en_buf = !rst_n || (HAS_PBUF && (restart || bmoved || bmoved2 || (exec && (op == OP_MEM)))); // packet buffer pointer
 598171   wire gclk_ins, gclk_tmr, gclk_crc, gclk_txc, gclk_rxc, gclk_buf, gclk_pin;
          pemu_cg u_cg_ins (.clk(clk), .en(en_ins), .gclk(gclk_ins));
          pemu_cg u_cg_tmr (.clk(clk), .en(en_tmr), .gclk(gclk_tmr));
          pemu_cg u_cg_crc (.clk(clk), .en(en_crc), .gclk(gclk_crc));
          pemu_cg u_cg_txc (.clk(clk), .en(en_txc), .gclk(gclk_txc));
          pemu_cg u_cg_rxc (.clk(clk), .en(en_rxc), .gclk(gclk_rxc));
          pemu_cg u_cg_buf (.clk(clk), .en(en_buf), .gclk(gclk_buf));
          pemu_cg u_cg_pin (.clk(clk), .en(en_pin), .gclk(gclk_pin));
        
          // always clocked: four 1-bit flags
 2841128   always @(posedge clk) begin
 000400     if (!rst_n) begin
 000400       ev_last   <= 1'b0;
 000400       ev_arm    <= 1'b0;
 000400       line_pend <= 1'b0;
 000400       rx_lvl    <= 1'b0;
 000029     end else if (restart) begin
 000029       ev_last   <= pins_in[ev_pin];
 000029       ev_arm    <= 1'b1;
 000029       line_pend <= 1'b0;
 000029       rx_lvl    <= rx_s;
 2840680     end else if (ev_fire) begin
 000019       ev_last   <= pins_in[ev_pin];
        `ifndef BUG_EVENT_NO_ONESHOT
 000019       ev_arm    <= 1'b0;          // one-shot: the vector code re-arms with SET EVENT, 1
        `endif
 000019       line_pend <= 1'b0;
 000019       rx_lvl    <= rx_s;
 2840680     end else begin
 2840680       ev_last   <= pins_in[ev_pin];
 2840680       rx_lvl    <= rx_s;
 2840680       line_pend <= do_ins && tx_raw;
 2840661       if (do_ins && tx_raw) ob_q <= out_base;
 2840660       if (do_ins && ev_arm_wr) ev_arm <= ev_arm_val;
            end
          end
        
          // instruction registers: change only on reset, restart, an event or a tick
~223603   always @(posedge gclk_ins) if (`PEMU_CG_ON(en_ins)) begin
 000400     if (!rst_n) begin
 000400       pc          <= 6'd0;
 000400       x           <= 16'd0;
 000400       y           <= 16'd0;
 000400       osr         <= 16'd0;
 000400       osr_cnt     <= 5'd16;
 000400       isr         <= 16'd0;
 000400       isr_cnt     <= 5'd0;
 000400       dly         <= 3'd0;
 000400       last_pins   <= 16'd0;
 000400       irq_waiting <= 1'b0;
 000400       stall_q     <= 1'b0;
 000400       pins_out_r  <= 16'd0;
 000400       pins_dir_r  <= 16'd0;
 000029     end else if (restart) begin
 000029       pc          <= start_pc;
 000029       x           <= 16'd0;
 000029       y           <= 16'd0;
 000029       osr         <= 16'd0;
 000029       osr_cnt     <= 5'd16;
 000029       isr         <= 16'd0;
 000029       isr_cnt     <= 5'd0;
 000029       dly         <= 3'd0;
 000029       last_pins   <= pins_in;
 000029       irq_waiting <= 1'b0;
 000029       stall_q     <= 1'b0;
 000029       pins_dir_r  <= own;
 000019     end else if (ev_fire) begin
              // pin-event vector: resynchronise to the vector, like a restart that keeps the data
 000019       pc          <= ev_pc;
 000019       isr         <= 16'd0;
 000019       isr_cnt     <= 5'd0;
 000019       dly         <= 3'd0;
 000019       irq_waiting <= 1'b0;
 000019       stall_q     <= 1'b0;
 000019       last_pins   <= pins_in;
~223155     end else if (tick) begin
 223155       last_pins <= pins_in;
 215149       if (dly != 3'd0) begin
 008006         dly <= dly - 3'd1;
 215149       end else begin
        `ifdef BUG_SIDE_ONLY_ON_DONE
                if (done) pins_out_r <= nx_pout;                               // planted bug: side-set lost while stalled
        `else
 215149         pins_out_r  <= nx_pout;
        `endif
 215149         irq_waiting <= nx_irq_waiting;
 215149         stall_q     <= !done;
 215149         pins_dir_r  <= nx_pdir;                // equals side_pdir while stalled: direction writes only come with done
 189570         if (done) begin
 025579           pc       <= nx_pc;
 025579           x        <= nx_x;
 025579           y        <= nx_y;
 025579           osr      <= nx_osr;
 025579           osr_cnt  <= nx_osr_cnt;
 025579           isr      <= nx_isr;
 025579           isr_cnt  <= nx_isr_cnt;
        `ifdef BUG_DELAY_EXTRA
                  dly      <= (dly_field != 3'd0) ? dly_field + 3'd1 : 3'd0;  // planted bug: one tick too long
        `else
 025579           dly      <= dly_field;
        `endif
                end
              end
            end
          end
        
          // timer (counts clocks while enabled) and tick divider
~598171   always @(posedge gclk_tmr) if (`PEMU_CG_ON(en_tmr)) begin
 000400     if (!rst_n) begin
 000400       timer   <= 16'd0;
 000400       div_cnt <= 17'd0;
 000400       fracc   <= 4'd0;
 000400       stretch <= 1'b0;
 000029     end else if (restart) begin
 000029       timer   <= 16'd0;
 000029       div_cnt <= div_n;         // = CLKDIV: first instruction runs on the next clock
 000029       fracc   <= 4'd0;
 000029       stretch <= 1'b0;
 597723     end else if (ev_fire) begin
~000019       if (timer != 16'hFFFF) timer <= timer + 16'd1;
 000019       div_cnt <= div_n;         // CLKDIV (next clock), or mid-bit with clock recovery
 597723     end else begin
 597723       div_cnt <= div_n;
 597723       stretch <= stretch_n;
 374568       if (tick) fracc <= frac_sum[3:0];
~597723       if (enable) begin
 000001         if (mark)                   timer <= 16'd1;     // timer = clocks elapsed since MARK
 504807         else if (timer != 16'hFFFF) timer <= timer + 16'd1;
              end
            end
          end
        
          // CRC unit
~224262   always @(posedge gclk_crc) if (`PEMU_CG_ON(en_crc)) begin
 000400     if (!rst_n) begin
 000400       crc     <= 32'd0;
 000400       crc_buf <= 16'd0;
 000400       crc_n   <= 5'd0;
 000029     end else if (restart) begin
 000029       crc_buf <= 16'd0;
 000029       crc_n   <= 5'd0;
 223827     end else if (ev_fire) begin
~000006       if (crc_busy) begin
%000000         crc     <= crc_step;
%000000         crc_buf <= crc_buf >> 1;
%000000         crc_n   <= crc_n - 5'd1;
              end
 223827     end else begin
 000075       if (crc_load) begin
 000075         crc_buf <= crc_load_bits;
 000075         crc_n   <= crc_load_n;
 223080       end else if (crc_busy) begin
 000672         crc     <= crc_step;
 000672         crc_buf <= crc_buf >> 1;
 000672         crc_n   <= crc_n - 5'd1;
              end
 198323       if (tick && (dly == 3'd0) && done && !crc_load && !crc_busy) crc <= nx_crc;
            end
          end
        
          // TX line coder (serializer)
~192585   always @(posedge gclk_txc) if (`PEMU_CG_ON(en_txc)) begin
 000400     if (!rst_n) begin
 000400       coder_own <= 1'b0;
 000400       cbuf      <= 16'd0;
 000400       ccnt      <= 5'd0;
 000400       cur       <= 1'b0;
 000400       mact      <= 1'b0;
 000400       line      <= 1'b0;
 000400       trun      <= 3'd0;
 000400       tlast     <= 1'b0;
 000400       coder_lvl <= 1'b0;
 000029     end else if (restart) begin
 000029       coder_own <= 1'b0;
 000029       cbuf      <= 16'd0;
 000029       ccnt      <= 5'd0;
 000029       mact      <= 1'b0;
 000029       cur       <= 1'b0;
 000029       line      <= pins_out_r[out_base];
 000029       coder_lvl <= pins_out_r[out_base];
 000029       trun      <= 3'd0;
 000029       tlast     <= 1'b0;
 192137     end else if (ev_fire) begin
 000019       cbuf      <= 16'd0;         // both line coders restart
 000019       ccnt      <= 5'd0;
 000019       mact      <= 1'b0;
 000019       coder_own <= 1'b0;
 000019       line      <= line_e;
 000019       coder_lvl <= line_e;
 000019       trun      <= 3'd0;
 000019       tlast     <= 1'b0;
 192137     end else begin
 000019       if (do_ins && tx_raw) coder_own <= 1'b0;
 189488       else if (tx_emit)     coder_own <= 1'b1;
 192137       cbuf      <= cbuf_n;
 192137       ccnt      <= ccnt_n;
 192137       mact      <= mact_n;
 192137       cur       <= cur_n;
 192137       line      <= line_n;
 192137       coder_lvl <= lvl_n;
 000019       if (do_ins && tx_raw) begin
 000019         trun  <= 3'd0;
 000019         tlast <= 1'b0;
 189488       end else if (tx_emit) begin
 002630         trun  <= ((tx_bit == tlast) && (trun != 3'd0)) ? trun_inc : 3'd1;
 002630         tlast <= tx_bit;
              end
            end
          end
        
          // RX line coder (deserializer)
~119690   always @(posedge gclk_rxc) if (`PEMU_CG_ON(en_rxc)) begin
 000400     if (!rst_n) begin
 000400       rbuf  <= 16'd0;
 000400       rcnt  <= 5'd0;
 000400       rprev <= 1'b0;
 000400       rrun  <= 3'd0;
 000400       rlast <= 1'b0;
 000029     end else if (restart) begin
 000029       rbuf  <= 16'd0;
 000029       rcnt  <= 5'd0;
 000029       rprev <= rx_s;
 000029       rrun  <= 3'd0;
 000029       rlast <= 1'b0;
 119242     end else if (ev_fire) begin
 000019       rbuf  <= (manch_rx && rx_sample) ? {15'd0, rx_s} : 16'd0;   // Manchester: the edge is the first bit
 000019       rcnt  <= (manch_rx && rx_sample) ? 5'd1 : 5'd0;
 000019       rprev <= rx_lvl;        // level before the edge, for NRZI decoding of the first bit
 000019       rrun  <= 3'd0;
 000019       rlast <= 1'b0;
 119242     end else begin
 119242       rbuf <= r_app ? (r_base | ({15'd0, rx_d} << rc_base)) : r_base;
              // end of a Manchester frame: a word in progress (bits waiting, or bits already in the ISR) is
              // completed with zeros (the bits above rcnt are 0)
 119242       rcnt <= r_app ? (rc_base + 5'd1) : ((rx_lost && ((rc_base != 5'd0) || (isr_cnt != 5'd0))) ? 5'd16 : rc_base);
 005858       if (rx_sample) begin
 005858         rprev <= rx_s;
 005858         rlast <= rx_d;
 005858         rrun  <= manch_rx ? 3'd0 : (((rx_d == rlast) && (rrun != 3'd0)) ? rrun_inc : 3'd1);
 102695       end else if (manch_rx && rx_code && tick) begin
 010689         rrun  <= rrun_inc;    // Manchester receive: a bit time without a mid-bit edge
              end
            end
          end
        
          // packet buffer pointer: clocked only around MEM instructions
          // output phase registers: clocked only with OUT_PHASE (see above)
~000400   always @(posedge gclk_pin) if (`PEMU_CG_ON(en_pin)) begin
~000400     if (!rst_n) begin
 000400       po_q <= 16'd0;
 000400       pd_q <= 16'd0;
%000000     end else begin
%000000       po_q <= pins_out_c;
%000000       pd_q <= pins_dir_r;
            end
          end
        
~002029   always @(posedge gclk_buf) if (`PEMU_CG_ON(en_buf)) begin
 001600     if (!rst_n || restart) begin
 000429       bptr    <= 6'd0;
 000429       bmoved  <= 1'b1;
 000429       bmoved2 <= 1'b1;
 000429       buf_act <= 1'b0;
 001600     end else begin
 001600       bmoved2 <= bmoved;
 000011       if (mem_ins && (arg[7:6] == 2'd2)) bptr <= arg[5:0];
 001142       else if (mem_ins && !arg[7])       bptr <= bptr + 6'd1;     // read and write step the pointer
 001600       bmoved <= mem_ins && (arg[7:6] != 2'd3);
 001134       if (HAS_PBUF && exec && (op == OP_MEM)) buf_act <= 1'b1;                // asked for on the first try
            end
          end
        `undef PEMU_CG_ON
        
        endmodule
        
