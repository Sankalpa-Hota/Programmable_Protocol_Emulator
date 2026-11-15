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
 3546748     input  wire        clk,
~000108     input  wire        rst_n,
        
            // control from the host
 000075     input  wire        enable,
 000069     input  wire        restart,
 000078     input  wire        fifo_clear,
        
            // configuration
~000016     input  wire [15:0] clkdiv,
~000008     input  wire [3:0]  clkfrac,      // fractional divider: average tick period = CLKDIV + 1 + CLKFRAC/16 clocks
 000115     input  wire [5:0]  wrap_top,
~000019     input  wire [5:0]  wrap_bot,
 000019     input  wire [5:0]  start_pc,
 000028     input  wire [3:0]  out_base,
 000017     input  wire [4:0]  out_count,
~000009     input  wire        out_phase,    // pins change half a tick after the instruction (bit boundary with RX_SYNC)
 000024     input  wire [3:0]  set_base,
 000035     input  wire [2:0]  set_count,
 000021     input  wire [3:0]  side_base,
 000014     input  wire [1:0]  side_count,
~000006     input  wire        side_dir,     // 1: side-set drives pin directions (open-drain clocks)
 000019     input  wire [3:0]  in_base,
 000018     input  wire [3:0]  jmp_pin,
~000021     input  wire [13:0] shiftcfg,
~000022     input  wire [31:0] poly,
 000029     input  wire [15:0] own,          // owned pins: they become outputs on restart
 000019     input  wire        ev_en,        // pin-event vector: when pin ev_pin changes to level ev_pol,
 000016     input  wire        ev_pol,       //   the engine jumps to ev_pc from any state (waits, delays,
 000020     input  wire [3:0]  ev_pin,       //   stalls), dropping partial ISR bits; registers, OSR and
 000024     input  wire [5:0]  ev_pc,        //   FIFOs are kept; one-shot, re-armed by SET EVENT, 1
            // line coder (SETCFG[15:7])
~000005     input  wire [1:0]  tx_mode,      // 0 off (OUT PINS writes pins), 1 serial, 2 NRZI, 3 Manchester
~000005     input  wire        tx_diff,      // also drive pin OUT_BASE+1 with the complement
~000007     input  wire [2:0]  stuff_n,      // 0 off, else bit stuffing after N bits (TX) / destuffing (RX)
~000006     input  wire        stuff_any,    // 1: N equal bits (CAN rule), 0: N ones (USB rule)
~000003     input  wire        rx_sync,      // re-align the divider to mid-bit on transitions of IN_BASE
~000005     input  wire        rx_code,      // IN PINS reads the RX deserializer
~000006     input  wire        rx_nrzi,      // NRZI-decode received bits (also implied by tx_mode = 2)
        
            // program memory (synchronous read: instr is the word at the fetch_pc of the previous clock)
 005207     output wire [5:0]  fetch_pc,
 039890     output wire        fetch_en,     // the PC can change at the next edge: read the program memory
 006005     input  wire [15:0] instr,
 005207     output wire [5:0]  dbg_pc,
        
            // pins
 433856     input  wire [15:0] pins_in,
 001213     output wire [15:0] pins_out,
 000060     output wire [15:0] pins_dir,
        
            // shared IRQ flags
 000124     input  wire [7:0]  irq_in,
 000525     output reg  [7:0]  irq_set,
 000017     output reg  [7:0]  irq_clr,
        
            // host side of the FIFOs
 000148     input  wire        tx_push,
 069964     input  wire [15:0] tx_wdata,
 000018     output wire        tx_full,
 000033     input  wire        rx_pop,
 000013     output wire [15:0] rx_rdata,
 000134     output wire        rx_empty,
        
            // packet buffer: the program memory of the partner engine, lent while that engine is stopped
~000026     output wire [5:0]  buf_addr,     // word address (the pointer)
 000008     output wire        buf_we,       // MEM WRITE completes this clock
 000151     output wire [15:0] buf_wdata,
~000010     output reg         buf_act,      // a MEM instruction ran since restart: ask for the partner's memory
 000233     output wire        buf_rd,       // the pointer moved: the lent memory must read the new word
 000034     input  wire        buf_ok,       // the partner's memory takes buf_addr / buf_we this clock
 000034     input  wire        buf_rvalid,   // buf_q (the top level's capture of the partner's memory output) is
                                             //   the word at buf_addr if the pointer has not moved for two clocks
 000023     input  wire [15:0] buf_q,
        
            // debug / status
 000266     output wire [15:0] dbg_x,
 000520     output wire [31:0] dbg_crc,
 000195     output wire        stalled,
 008557     output wire        dly_pending
        );
        
          // optional units: a unit left out sees a constant configuration and is pruned by synthesis
~000108   wire [1:0]  tx_mode_e = (HAS_LINE_CODER || (tx_mode == 2'd0)) ? tx_mode : 2'd1;
~000108   wire [2:0]  stuff_n_e = HAS_LINE_CODER ? stuff_n : 3'd0;
~000108   wire        rx_nrzi_e = HAS_LINE_CODER ? rx_nrzi : 1'b0;
~000108   wire        tx_diff_e = HAS_LINE_CODER ? tx_diff : 1'b0;
~000108   wire [31:0] poly_e    = HAS_CRC ? poly : 32'd0;
        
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
        
 000019   wire       out_right  = shiftcfg[0];
 000017   wire       in_right   = shiftcfg[1];
 000017   wire       autopull   = shiftcfg[2];
 000016   wire       autopush   = shiftcfg[3];
 001172   wire [4:0] pull_th    = (shiftcfg[7:4] == 4'd0) ? 5'd16 : {1'b0, shiftcfg[7:4]};
 001172   wire [4:0] push_th    = (shiftcfg[11:8] == 4'd0) ? 5'd16 : {1'b0, shiftcfg[11:8]};
 000021   wire       crc_on_out = HAS_CRC && shiftcfg[12];
~000007   wire       crc_on_in  = HAS_CRC && shiftcfg[13];
        
 005209   wire [3:0] op   = instr[15:12];
 004730   wire [2:0] ds   = instr[11:9];
 006005   wire [8:0] arg  = instr[8:0];
 005044   wire [4:0] nbit = {1'b0, arg[3:0]} + 5'd1;   // 1..16 for IN / OUT
          // nbit ones (bit k set when arg[3:0] >= k): decoded from the field, no adder in front
~005489   reg  [15:0] nmask;
          integer     nk;
 001728   always @* for (nk = 0; nk < 16; nk = nk + 1) nmask[nk] = (arg[3:0] >= nk);
        
          // ------------------------------------------------------------------
          // state
          // ------------------------------------------------------------------
 005207   reg [5:0]  pc;
 000266   reg [15:0] x;
 000243   reg [15:0] y;
 000101   reg [15:0] osr;
 000151   reg [4:0]  osr_cnt;
 000151   reg [15:0] isr;
 000301   reg [4:0]  isr_cnt;
 011027   reg [2:0]  dly;
~050108   reg [16:0] div_cnt;              // 17 bits: a stretched period of the largest divider still fits
%000000   reg [3:0]  fracc;                // fractional divider accumulator
%000000   reg        stretch;              // this tick period is one clock longer
%000000   reg        coder_own;            // the line coder drives its pins (until a raw pin write)
~112317   reg [15:0] timer;
 000520   reg [31:0] crc;
 000069   reg [15:0] crc_buf;
 001098   reg [4:0]  crc_n;
 024637   reg [15:0] last_pins;
~000003   reg        irq_waiting;
 000195   reg        stall_q;
 004022   reg        ev_last;              // event pin level at the previous clock
 000054   reg        ev_arm;               // event vector armed (one-shot)
 001213   reg [15:0] pins_out_r;           // pin values written by instructions and side-set
 000060   reg [15:0] pins_dir_r;           // pin directions written by instructions and side-set
%000000   reg [15:0] po_q, pd_q;           // pin values and directions as driven, with OUT_PHASE
~000026   reg [5:0]  bptr;                 // packet buffer pointer
 000233   reg        bmoved;               // the pointer changed at the last clock edge: buf_q is not yet its word
 000233   reg        bmoved2;              // ... or at the edge before (the top level captures the word one clock later)
          // TX line coder: serializer
%000000   reg [15:0] cbuf;                 // bits waiting, next bit in bit 0
%000000   reg [4:0]  ccnt;
%000000   reg        cur;                  // bit being sent (Manchester)
%000000   reg        mact;                 // a coded bit period is in progress
 000006   reg        line;                 // line level (NRZI state / idle level)
%000000   reg [2:0]  trun;                 // run length of equal transmitted bits
%000000   reg        tlast;
 000006   reg        coder_lvl;            // registered coder output
%000000   reg        line_pend;            // a raw pin write just set the line: its level is pins_out_r[ob_q]
%000000   reg  [3:0] ob_q;                 // OUT_BASE of that raw write (OUT_BASE may change in the next clock)
          // RX line coder: deserializer
%000000   reg [15:0] rbuf;                 // received bits, first in bit 0
%000000   reg [4:0]  rcnt;
 000015   reg        rprev;                // previous sample (NRZI decode)
%000000   reg [2:0]  rrun;
%000000   reg        rlast;
 021952   reg        rx_lvl;               // IN_BASE level at the previous clock (clock recovery)
        
          assign dbg_pc      = pc;
          assign dbg_x       = x;
          assign dbg_crc     = crc;
          assign stalled     = stall_q;
          assign dly_pending = (dly != 3'd0);
        
 000309   wire crc_busy = (crc_n != 5'd0);
        
          // ------------------------------------------------------------------
          // FIFOs
          // ------------------------------------------------------------------
 000051   wire [15:0] tx_head;
 000188   wire        tx_empty;
 000011   wire        rx_full;
 000060   reg         tx_pop_eng;
 000079   reg         rx_push_eng;
 000025   reg  [15:0] rx_wdata_eng;
        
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
 3466301   function [15:0] rev16;
            input [15:0] v;
 3466301     integer k;
 3466301     begin
 55460816       for (k = 0; k < 16; k = k + 1) rev16[k] = v[15-k];
            end
          endfunction
        
          // n ones from bit 0 up (all ones for n >= 16), as a thermometer code: bit k is (n > k).
          // Sixteen small comparators instead of a shifter and a subtractor.
 148012   function [15:0] lowmask;
            input [4:0] n;
 148012     integer k;
 148012     begin
 2368192       for (k = 0; k < 16; k = k + 1) lowmask[k] = (n > k);
            end
          endfunction
        
          // rotate left: the upper half of {v, v} shifted left (no 16 - s subtractor)
 296024   function [15:0] rotl16;
            input [15:0] v;
            input [3:0]  s;
 296024     reg   [31:0] d;
 296024     begin
 296024       d      = {v, v} << s;
 296024       rotl16 = d[31:16];
            end
          endfunction
        
          // write the low n bits of val into vec starting at position base (wrapping):
          // rotate the value and a mask of n ones by base, then merge
 148012   function [15:0] put_bits;
            input [15:0] vec;
            input [15:0] val;
            input [3:0]  base;
            input [4:0]  n;
 148012     reg   [15:0] m;
 148012     begin
 148012       m        = rotl16(lowmask(n), base);
 148012       put_bits = (vec & ~m) | (rotl16(val, base) & m);
            end
          endfunction
        
          // pins rotated so that bit 0 is pin in_base
 433856   wire [31:0] pins_dbl = {pins_in, pins_in};
 280977   wire [15:0] pins_rot = pins_dbl[{1'b0, in_base} +: 16];
        
        `ifdef BUG_NO_PULL_JUSTIFY
          wire [15:0] pull_word = tx_head;                                       // planted bug: no justification
        `else
 2954092   wire [15:0] pull_word = out_right ? tx_head : (tx_head << (5'd16 - pull_th));
        `endif
        
          // ------------------------------------------------------------------
          // tick generation
          // ------------------------------------------------------------------
~000016   wire [16:0] tgt   = {1'b0, clkdiv} + {16'd0, stretch};   // last count of this tick period
 039719   wire tick  = enable && (div_cnt == tgt);
~000008   wire [4:0]  frac_sum  = {1'b0, fracc} + {1'b0, clkfrac};
~3546787   wire        stretch_n = restart ? 1'b0 : (tick ? frac_sum[4] : stretch);
        `ifdef BUG_EVENT_LEVEL
          wire ev_fire = enable && ev_en && ev_arm && (pins_in[ev_pin] == ev_pol);         // planted bug: level, not edge
        `else
 000015   wire ev_fire = enable && ev_en && ev_arm && (pins_in[ev_pin] == ev_pol) && (ev_last != ev_pol);
        `endif
 038999   wire exec  = tick && (dly == 3'd0) && !restart && !ev_fire;
        
          // ---------------- line coder (combinational part) ----------------
~000007   wire        tx_on     = (tx_mode_e != 2'd0);
        `ifdef BUG_STUFF_LATE
          wire        stuff_due = (stuff_n_e != 3'd0) && (trun == stuff_n_e + 3'd1) && (stuff_any || tlast);   // planted bug
        `else
%000000   wire        stuff_due = (stuff_n_e != 3'd0) && (trun == stuff_n_e) && (stuff_any || tlast);
        `endif
%000000   wire        tx_emit   = tick && tx_on && !restart && !ev_fire && ((ccnt != 5'd0) || stuff_due);
%000000   wire        tx_pop    = tx_emit && !stuff_due;
~094356   wire        tx_bit    = stuff_due ? ~tlast : cbuf[0];
%000000   wire [4:0]  c_base    = ccnt - {4'd0, tx_pop};
          // stall compares against n = arg + 1, with the arithmetic moved onto the registers so the
          // instruction field only meets one comparator
 000411   wire [5:0]  push_k    = {1'b0, push_th} - {1'b0, isr_cnt} - 6'd1;       // IN reaches push_th when arg >= push_k
 002591   wire        push_now  = push_k[5] || ({2'd0, arg[3:0]} >= push_k);
%000000   wire        ser_full  = c_base[4] || ({1'b0, arg[3:0]} >= (5'd16 - c_base));   // c_base + n > 16
~3546856   wire [15:0] b_base    = tx_pop ? (cbuf >> 1) : cbuf;
        
 021952   wire        rx_s      = pins_in[in_base];
~000002   wire        manch_rx  = (tx_mode_e == 2'd3);
 3514296   wire        rx_d      = manch_rx ? rx_s :                                // Manchester: the level after the mid-bit edge
 3459185                           (((tx_mode_e == 2'd2) || rx_nrzi_e) ? (rx_s == rprev) : rx_s);   // NRZI: no change = 1
%000000   wire        r_stuff   = !manch_rx && (stuff_n_e != 3'd0) && (rrun == stuff_n_e) && (stuff_any || rlast);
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
~000026   wire [16:0] rx_win    = {1'b0, clkdiv} - {3'd0, clkdiv[15:2]};
        `ifdef BUG_MANCH_RX_NO_WINDOW
          wire        rx_mid    = 1'b1;                                            // planted bug: boundary edges count too
        `else
 000108   wire        rx_mid    = !manch_rx || ev_fire || (rrun != 3'd0) || (div_cnt >= rx_win);
        `endif
 004383   wire        rx_resync = rx_sync && (rx_s != rx_lvl) && rx_mid;
~001562   wire [16:0] rx_reload = manch_rx ? 17'd0 : {2'b0, clkdiv[15:1]};       // Manchester: restart at the edge
~3514296   wire        rx_sample = manch_rx ? (rx_resync && rx_code && !restart)
 3514296                                    : (tick && rx_code && !restart && !ev_fire);
%000000   wire        rx_lost   = manch_rx && rx_code && (rrun >= 3'd2);           // two bit times without a mid-bit edge
        
          // side-set and delay split of the DS field
~002635   wire [2:0] side_val  = ds >> (3 - side_count);
 000114   wire [2:0] dly_mask  = 3'b111 >> side_count;
 004562   wire [2:0] dly_field = ds & dly_mask;
        
          // ------------------------------------------------------------------
          // CRC step (1 bit per clock, reflected form)
          // ------------------------------------------------------------------
          // CRC width follows the polynomial: in reflected form the top set bit of POLY is
          // bit (width - 1), so smearing it to the right gives the mask of used CRC bits.
          // crc_mask[i] = OR of poly_e[31:i], built as a chain (31 two-input ORs; POLY is configuration,
          // so the chain's depth does not matter).
~000027   wire [31:0] crc_mask;
          assign crc_mask[31] = poly_e[31];
          genvar gm;
          generate
            for (gm = 0; gm < 31; gm = gm + 1) begin : g_crc_mask
              assign crc_mask[gm] = crc_mask[gm + 1] | poly_e[gm];
            end
          endgenerate
 000535   wire [31:0] crc_step = ((crc >> 1) ^ (((crc[0] ^ crc_buf[0]) != 1'b0) ? poly_e : 32'd0)) & crc_mask;
        
          // ------------------------------------------------------------------
          // execute (combinational)
          // ------------------------------------------------------------------
 010240   reg        done;
 006506   reg [5:0]  nx_pc;
 000266   reg [15:0] nx_x, nx_y, nx_osr, nx_isr;
 000301   reg [4:0]  nx_osr_cnt, nx_isr_cnt;
 001213   reg [15:0] nx_pout, nx_pdir, side_pdir;
 000520   reg [31:0] nx_crc;
 000309   reg        crc_load;
~000023   reg [15:0] crc_load_bits;
 000289   reg [4:0]  crc_load_n;
 000140   reg        mark;
~000003   reg        nx_irq_waiting;
        
          // scratch values
 140447   reg [15:0] src_v;
 003321   reg [15:0] val;
 001547   reg [15:0] osr_s;
 007647   reg [4:0]  cnt_s;
 006940   reg [4:0]  cnt_sum;
 000618   reg [15:0] isr_s;
 004589   reg        need_crc;
 001701   reg        cond;
 010544   reg [3:0]  wpin;
 001538   reg [2:0]  mov_dst;
          // one shared pin-write unit for OUT / MOV / SET to pins or pin directions
 012021   reg [15:0] side_res;
          // shared shift datapath (OUT and IN never execute in the same tick)
 000103   reg [15:0] osr_in;               // OSR after an autopull refill (OUT)
 013091   reg [15:0] in_val;               // IN source bits, masked to n
~001759   reg [31:0] shl32;                // {16'b0, OSR or ISR} << n
~006651   reg [31:0] shr32;                // {0, OSR} or {IN bits, ISR} >> n
 000502   reg [15:0] wire_bits;            // OUT bits in the order they leave (CRC feed, serializer)
 000024   reg [15:0] push_raw;             // word to push, before right-justification
 000025   reg [4:0]  push_cnt;
          // line coder requests from the instruction being executed
%000000   reg        tx_app;               // OUT PINS appends bits to the serializer
%000000   reg [15:0] tx_app_bits;
%000000   reg [4:0]  tx_app_n;
%000000   reg        tx_raw;               // SET / MOV PINS wrote the coder pin directly
%000000   reg        rx_take;              // IN PINS takes bits from the deserializer
%000000   reg [4:0]  rx_take_n;
 000065   reg        ev_arm_wr;            // SET EVENT
 000008   reg        ev_arm_val;
 001253   reg        pw_en;
 001948   reg        pw_dir;
 002221   reg [15:0] pw_val;
 000473   reg [15:0] out_val;              // OUT value, for the pin-write unit
 129307   reg [15:0] mov_val;              // MOV value, for the pin-write unit
 004252   reg [3:0]  pw_base;
 004454   reg [4:0]  pw_n;
        
 3546856   always @* begin
 3546856     done           = 1'b0;
        `ifdef BUG_WRAP_IGNORED
            nx_pc          = pc + 6'd1;                                          // planted bug: no wrap
        `else
 3546856     nx_pc          = (pc == wrap_top) ? wrap_bot : pc + 6'd1;
        `endif
 3546856     nx_x           = x;
 3546856     nx_y           = y;
 3546856     nx_osr         = osr;
 3546856     nx_osr_cnt     = osr_cnt;
 3546856     nx_isr         = isr;
 3546856     nx_isr_cnt     = isr_cnt;
 3546856     nx_pout        = pins_out_r;
 3546856     nx_pdir        = pins_dir_r;
 3546856     side_pdir      = pins_dir_r;
 3546856     nx_crc         = crc;
 3546856     crc_load       = 1'b0;
 3546856     crc_load_bits  = 16'd0;
 3546856     crc_load_n     = 5'd0;
 3546856     mark           = 1'b0;
 3546856     nx_irq_waiting = irq_waiting;
 3546856     side_res       = 16'd0;
 3546856     tx_app         = 1'b0;
 3546856     tx_app_bits    = 16'd0;
 3546856     tx_app_n       = 5'd0;
 3546856     tx_raw         = 1'b0;
 3546856     rx_take        = 1'b0;
 3546856     rx_take_n      = 5'd0;
 3546856     ev_arm_wr      = 1'b0;
 3546856     ev_arm_val     = 1'b0;
 3546856     pw_en          = 1'b0;
 3546856     pw_dir         = 1'b0;
 3546856     pw_val         = 16'd0;
 3546856     pw_base        = 4'd0;
 3546856     pw_n           = 5'd0;
 3546856     irq_set        = 8'd0;
 3546856     irq_clr        = 8'd0;
 3546856     tx_pop_eng     = 1'b0;
 3546856     rx_push_eng    = 1'b0;
 3546856     rx_wdata_eng   = 16'd0;
 3546856     src_v          = 16'd0;
 3546856     val            = 16'd0;
 3546856     osr_s          = osr;
 3546856     cnt_s          = osr_cnt;
 3546856     cnt_sum        = 5'd0;
 3546856     isr_s          = isr;
 3546856     need_crc       = 1'b0;
 3546856     cond           = 1'b0;
 3546856     wpin           = 4'd0;
 3546856     mov_dst        = 3'd0;
        
            // common source selector for IN and MOV
 3546856     case ((op == OP_MOV) ? arg[2:0] : arg[8:6])
 1443640       3'd0: src_v = pins_rot;
 345414       3'd1: src_v = x;
 189913       3'd2: src_v = y;
 213287       3'd3: src_v = 16'd0;
 441188       3'd4: src_v = timer;
 465171       3'd5: src_v = crc[15:0];
 202212       3'd6: src_v = isr;
 246031       3'd7: src_v = osr;
            endcase
        
            // ---- shared datapath, computed once for the current instruction ----
 3546856     osr_in    = (autopull && (osr_cnt >= pull_th)) ? pull_word : osr;
 3546856     in_val    = ((rx_code && (arg[8:6] == 3'd0)) ? rbuf : src_v) & nmask;
            // shift by nbit = arg + 1 as a fixed 1-bit shift then a shift by arg: the shifter's
            // select lines come straight from the instruction field, not through an adder
 3546856     shl32     = {15'd0, (op == OP_OUT) ? osr_in : isr, 1'b0} << arg[3:0];
 3546856     shr32     = {1'b0, ((op == OP_OUT) ? {16'd0, osr_in} : {in_val, isr}) >> 1} >> arg[3:0];
 3546856     wire_bits = out_right ? (osr_in & nmask) : (rev16(osr_in) & nmask);
 3546856     out_val   = out_right ? (osr_in & nmask) : shl32[31:16];
 3546856     case (arg[5:4])
 496218       2'd1:    mov_val = ~src_v;
 431515       2'd3:    mov_val = (arg[2:0] == 3'd6) ? {11'd0, isr_cnt} : (arg[2:0] == 3'd7) ? {11'd0, osr_cnt} : src_v;
 512027       2'd2:    mov_val = rev16(src_v);
 2107096       default: mov_val = src_v;
            endcase
 3546856     push_raw  = 16'd0;
 3546856     push_cnt  = 5'd0;
        
 3400113     if (exec) begin
              // side-set is applied every time the instruction is tried
 146743       side_res = put_bits(side_dir ? pins_dir_r : pins_out_r, {13'd0, side_val}, side_base, {3'd0, side_count});
~146743       if (side_dir) side_pdir = side_res;
 146743       else          nx_pout   = side_res;
 146743       nx_pdir = side_pdir;
        
 146743       case (op)
                // ------------------------------------------------------------
 011413         OP_JMP: begin
 011413           done = 1'b1;
 011413           case (arg[8:6])
 008493             3'd0: cond = 1'b1;
 000793             3'd1: cond = (x == 16'd0);
        `ifdef BUG_XDEC_BEFORE_TEST
                    3'd2: begin cond = (x != 16'd1); nx_x = x - 16'd1; end   // planted bug: tests the decremented value
        `else
 000279             3'd2: begin cond = (x != 16'd0); nx_x = x - 16'd1; end
        `endif
 000590             3'd3: cond = (y == 16'd0);
 000197             3'd4: begin cond = (y != 16'd0); nx_y = y - 16'd1; end
 000132             3'd5: cond = (x != y);
 000773             3'd6: cond = pins_in[jmp_pin];
        `ifdef BUG_OSRE_COND
                    3'd7: cond = (osr_cnt <= pull_th);                          // planted bug: off by one
        `else
 000156             3'd7: cond = (osr_cnt < pull_th);
        `endif
                  endcase
 010125           if (cond) nx_pc = arg[5:0];
                end
        
                // ------------------------------------------------------------
 054729         OP_WAIT: begin
 054729           case (arg[7:6])
 007406             2'd0: begin
 007406               wpin = arg[3:0];
 007406               done = (pins_in[wpin] == arg[8]);
                    end
 015315             2'd1: begin
 015315               wpin = in_base + arg[3:0];
 015315               done = (pins_in[wpin] == arg[8]);
                    end
 001825             2'd2: begin
 001825               done = (irq_in[arg[2:0]] == arg[8]);
        `ifndef BUG_IRQ_WAIT_NO_CLEAR
~001825               if (done && arg[8]) irq_clr[arg[2:0]] = 1'b1;
        `endif
                    end
 030183             2'd3: begin
 030183               wpin = in_base + arg[3:0];
        `ifdef BUG_EDGE_AS_LEVEL
                      done = (pins_in[wpin] == arg[8]);                         // planted bug: level, not edge
        `else
 030183               done = (last_pins[wpin] != arg[8]) && (pins_in[wpin] == arg[8]);
        `endif
                    end
                  endcase
                end
        
                // ------------------------------------------------------------
 004262         OP_IN: begin
 004262           val = in_val;                                         // pins / X / Y / ... or decoded line bits
 003595           if (in_right) isr_s = shr32[15:0];                    // (isr >> n) | (val << (16 - n))
 003595           else          isr_s = shl32[15:0] | val;              // (isr << n) | val
 004262           cnt_sum = (({1'b0, isr_cnt} + {1'b0, nbit}) > 6'd16) ? 5'd16 : isr_cnt + nbit;
 004262           need_crc = crc_on_in || (arg[8:6] == 3'd5);
 000006           if (need_crc && crc_busy) begin
 000006             done = 1'b0;
%000000           end else if (rx_code && (arg[8:6] == 3'd0) && (rcnt <= {1'b0, arg[3:0]})) begin
%000000             done = 1'b0;                              // wait for enough decoded bits
        `ifndef BUG_AUTOPUSH_NO_STALL
 003644           end else if (autopush && push_now && rx_full) begin
 003644             done = 1'b0;
        `endif
 000612           end else begin
 000612             done = 1'b1;
~000612             if (rx_code && (arg[8:6] == 3'd0)) begin
%000000               rx_take   = 1'b1;
%000000               rx_take_n = nbit;
                    end
~000612             if (crc_on_in) begin
%000000               crc_load      = 1'b1;
%000000               crc_load_bits = val;
%000000               crc_load_n    = nbit;
                    end
 000598             if (autopush && push_now) begin
 000014               rx_push_eng  = 1'b1;
 000014               push_raw     = isr_s;
 000014               push_cnt     = cnt_sum;
 000014               nx_isr       = 16'd0;
 000014               nx_isr_cnt   = 5'd0;
 000598             end else begin
 000598               nx_isr     = isr_s;
 000598               nx_isr_cnt = cnt_sum;
                    end
                  end
                end
        
                // ------------------------------------------------------------
 034583         OP_OUT: begin
 033232           if (autopull && (osr_cnt >= pull_th)) cnt_s = 5'd0;
 020910           if (out_right) begin
 013673             val   = osr_in & nmask;
 013673             osr_s = shr32[15:0];                                // osr >> n
 020910           end else begin
 020910             val   = shl32[31:16];                               // osr >> (16 - n)
 020910             osr_s = shl32[15:0];                                // osr << n
                  end
 034583           cnt_sum  = (({1'b0, cnt_s} + {1'b0, nbit}) > 6'd16) ? 5'd16 : cnt_s + nbit;
 034583           need_crc = crc_on_out || (arg[8:6] == 3'd7);
 033197           if (autopull && (osr_cnt >= pull_th) && tx_empty) begin
 033197             done = 1'b0;
 000021           end else if (need_crc && crc_busy) begin
 000021             done = 1'b0;
~001365           end else if (tx_on && (arg[8:6] == 3'd0) && ser_full) begin
%000000             done = 1'b0;                              // serializer full
 001365           end else begin
 001365             done = 1'b1;
 001340             if (autopull && (osr_cnt >= pull_th)) tx_pop_eng = 1'b1;
 001365             nx_osr     = osr_s;
 001365             nx_osr_cnt = cnt_sum;
 001056             if (need_crc) begin
 000309               crc_load      = 1'b1;
        `ifdef BUG_CRC_MSB_ORDER
                      crc_load_bits = val;                                       // planted bug: wrong bit order for MSB-first
        `else
 000309               crc_load_bits = wire_bits;
        `endif
 000309               crc_load_n    = nbit;
                    end
 001365             case (arg[8:6])
 000199               3'd0: begin
~000199                 if (tx_on) begin                      // bits go to the line coder, in wire order
%000000                   tx_app      = 1'b1;
%000000                   tx_app_bits = wire_bits;
%000000                   tx_app_n    = nbit;
                        end
                      end
 000088               3'd1: nx_x = val;
 000055               3'd2: nx_y = val;
 000057               3'd5: nx_pc = val[5:0];
 000252               3'd6: begin nx_isr = val; nx_isr_cnt = nbit; end
 000714               default: ;
                    endcase
                  end
                end
        
                // ------------------------------------------------------------
 029890         OP_PP: begin
 022148           if (!arg[8]) begin
                    // PUSH
 000112             if (arg[7] && (isr_cnt < push_th)) begin
 000112               done = 1'b1;
 007565             end else if (rx_full) begin
 007565               done = !arg[6];
 007563               if (done) begin
 000002                 nx_isr     = 16'd0;
 000002                 nx_isr_cnt = 5'd0;
                      end
 000065             end else begin
 000065               done         = 1'b1;
 000065               rx_push_eng  = 1'b1;
 000065               push_raw     = isr;
 000065               push_cnt     = isr_cnt;
 000065               nx_isr       = 16'd0;
 000065               nx_isr_cnt   = 5'd0;
                    end
 022148           end else begin
                    // PULL
 000029             if (arg[7] && (osr_cnt < pull_th)) begin
 000029               done = 1'b1;
 022084             end else if (tx_empty) begin
 022084               done = !arg[6];
 022061               if (done) begin
 000023                 nx_osr     = x;           // filler from X; the OSR stays marked empty, so a program
 000023                 nx_osr_cnt = 5'd16;       // can tell an underrun (jmp !osre, pull ifempty)
                      end
 000035             end else begin
 000035               done       = 1'b1;
 000035               tx_pop_eng = 1'b1;
 000035               nx_osr     = pull_word;
 000035               nx_osr_cnt = 5'd0;
                    end
                  end
                end
        
                // ------------------------------------------------------------
 002752         OP_MOV: begin
 002752           case (arg[5:4])
 000653             2'd1:    val = ~src_v;
 000878             2'd3:    val = (arg[2:0] == 3'd6) ? {11'd0, isr_cnt} :          // %isr: bits in ISR
 000793                            (arg[2:0] == 3'd7) ? {11'd0, osr_cnt} : src_v;   // %osr: bits shifted out of OSR
 000182             2'd2:    val = rev16(src_v);
 001039             default: val = src_v;
                  endcase
 002752           mov_dst  = arg[8:6];
 002752           need_crc = (arg[2:0] == 3'd5) || (mov_dst == 3'd3);
 000012           if (need_crc && crc_busy) begin
 000012             done = 1'b0;
~002740           end else if (tx_on && (mov_dst == 3'd0) && ((ccnt != 5'd0) || stuff_due)) begin
%000000             done = 1'b0;                              // raw pin write waits for the coder to drain
 002740           end else begin
~002740             if (tx_on && (mov_dst == 3'd0)) tx_raw = 1'b1;
 002740             done = 1'b1;
 002740             case (mov_dst)
 000039               3'd1: nx_x = val;
 000780               3'd2: nx_y = val;
 000163               3'd3: nx_crc = {((arg[5:4] == 2'd1) ? 16'hFFFF : 16'h0000), val} & crc_mask;
 000836               3'd5: nx_pc = val[5:0];
 000489               3'd6: begin nx_isr = val; nx_isr_cnt = 5'd0; end
 000040               3'd7: begin nx_osr = val; nx_osr_cnt = 5'd0; end
 000393               default: ;                              // PINS and PINDIRS: the pin-write unit
                    endcase
                  end
                end
        
                // ------------------------------------------------------------
 006193         OP_IRQ: begin
 006193           case (arg[7:6])
 000600             2'd0: begin done = 1'b1; irq_set[arg[2:0]] = 1'b1; end
 000059             2'd1: begin done = 1'b1; irq_clr[arg[2:0]] = 1'b1; end
 005532             2'd2: begin
 000003               if (!irq_waiting) begin
 000003                 irq_set[arg[2:0]] = 1'b1;
 000003                 nx_irq_waiting    = 1'b1;
~005529               end else if (!irq_in[arg[2:0]]) begin
%000000                 done           = 1'b1;
%000000                 nx_irq_waiting = 1'b0;
                      end
                    end
 000002             default: done = 1'b1;
                  endcase
                end
        
                // ------------------------------------------------------------
 000995         OP_SET: begin
 000995           done = !(tx_on && (arg[8:6] == 3'd0) && ((ccnt != 5'd0) || stuff_due));   // raw write waits for the coder
 000995           case (arg[8:6])
~000142             3'd0: if (done) tx_raw = tx_on;
 000081             3'd1: nx_x = {10'd0, arg[5:0]};
 000052             3'd2: nx_y = {10'd0, arg[5:0]};
 000065             3'd3: begin ev_arm_wr = 1'b1; ev_arm_val = arg[0]; end
 000655             default: ;
                  endcase
                end
        
                // ------------------------------------------------------------
 000936         OP_LDI: begin
 000936           done = 1'b1;
 000684           if (arg[8]) nx_y = {8'd0, arg[7:0]};
 000252           else        nx_x = {8'd0, arg[7:0]};
                end
        
 000140         OP_MARK: begin
 000140           done = 1'b1;
 000140           mark = 1'b1;
                end
        
                // ------------------------------------------------------------
~000080         OP_MEM: if (!HAS_PBUF) done = 1'b1; else begin
 000080           case (arg[7:6])
 000044             2'd0: begin                                       // MEM READ: OSR = word at the pointer
        `ifdef BUG_MEM_READ_EARLY
                      done = buf_rvalid;                              // planted bug: ignores the memory's latency
        `else
 000044               done = buf_rvalid && !bmoved && !bmoved2;
        `endif
 000032               if (done) begin nx_osr = buf_q; nx_osr_cnt = 5'd0; end
                    end
 000010             2'd1: begin                                       // MEM WRITE: word at the pointer = ISR
 000010               done = buf_ok;
 000008               if (done) begin nx_isr = 16'd0; nx_isr_cnt = 5'd0; end
                    end
 000022             2'd2: done = 1'b1;                                // MEM SEEK n
 000004             default: begin done = 1'b1; nx_x = {10'd0, bptr}; end   // MEM TELL: X = pointer
                  endcase
                end
        
 000770         default: done = 1'b1;   // reserved opcodes act as NOP
              endcase
        
              // one shared right-justification shifter for autopush and PUSH
 146664       if (rx_push_eng) rx_wdata_eng = (in_right && (push_cnt != 5'd0)) ? (push_raw >> (5'd16 - push_cnt)) : push_raw;
        
              // pin writes are decoded beside done, gated only by the stalls that apply to them
 146743       case (op)
 034583         OP_OUT: if ((arg[8:6] == 3'd4) || ((arg[8:6] == 3'd0) && !tx_on)) begin
 004437           pw_en  = !(autopull && (osr_cnt >= pull_th) && tx_empty) && !(crc_on_out && crc_busy);
 004437           pw_dir = (arg[8:6] == 3'd4); pw_val = out_val; pw_base = out_base; pw_n = nbit;
                end
 002752         OP_MOV: if ((arg[8:6] == 3'd0) || (arg[8:6] == 3'd4)) begin
 000393           pw_en  = !((arg[2:0] == 3'd5) && crc_busy) && !((arg[8:6] == 3'd0) && tx_on && ((ccnt != 5'd0) || stuff_due));
 000393           pw_dir = (arg[8:6] == 3'd4); pw_val = mov_val; pw_base = out_base; pw_n = out_count;
                end
 000995         OP_SET: if ((arg[8:6] == 3'd0) || (arg[8:6] == 3'd4)) begin
 000607           pw_en  = !((arg[8:6] == 3'd0) && tx_on && ((ccnt != 5'd0) || stuff_due));
 000607           pw_dir = (arg[8:6] == 3'd4); pw_val = {10'd0, arg[5:0]}; pw_base = set_base; pw_n = {2'd0, set_count};
                end
 108413         default: ;
              endcase
        
              // the single shared pin-write unit (instruction writes win over side-set)
 145474       if (pw_en) begin
 000752         if (pw_dir) nx_pdir = put_bits(nx_pdir, pw_val, pw_base, pw_n);
 000517         else        nx_pout = put_bits(nx_pout, pw_val, pw_base, pw_n);
              end
            end
          end
        
          wire _unused_shr = &{shr32[31:16], 1'b0};    // only the low half of the right shift is used
        
          // Address for the synchronous program memory: the PC this engine will have after the
          // coming clock edge, so the memory output always holds the instruction at PC.
 3546787   assign fetch_pc = restart ? start_pc : (ev_fire ? ev_pc : ((exec && done) ? nx_pc : pc));
          // The PC changes only on reset, restart, an event or a tick, so the memory only needs a read
          // then; in other cycles its output still holds the instruction at PC. These signals are early
          // in the cycle (no instruction decode), so the read enable adds no delay to the critical paths.
          assign fetch_en = !rst_n || restart || ev_fire || tick;
        
          // ------------------------------------------------------------------
          // next-state helpers for the divider and the line coder
          // ------------------------------------------------------------------
 010240   wire        do_ins = exec && done;                       // an instruction completes this clock
        
          // packet buffer outputs (the pointer registers are a gated group below)
 000060   wire        mem_ins = HAS_PBUF && do_ins && (op == OP_MEM);
          assign buf_addr  = bptr;
          assign buf_we    = mem_ins && (arg[7:6] == 2'd1);
          assign buf_wdata = isr;
          assign buf_rd    = bmoved;
        
~3546787   wire [16:0] div_n = restart ? {1'b0, clkdiv} :
 3322122                       (!enable ? div_cnt :
~224665                       (rx_resync ? rx_reload :             // clock recovery
 224650                       (ev_fire ? tgt :
 162481                       ((div_cnt == tgt) ? 17'd0 : div_cnt + 17'd1))));
        
          // serializer
%000000   wire        tx_append = do_ins && tx_app;
~3546856   wire [15:0] cbuf_n    = tx_append ? (b_base | (tx_app_bits << c_base)) : b_base;
~3546856   wire [4:0]  ccnt_n    = tx_append ? (c_base + tx_app_n) : c_base;
~3546856   wire        mact_n    = (do_ins && tx_raw) ? 1'b0 : (tx_emit ? 1'b1 : ((tick && tx_on) ? 1'b0 : mact));
~3546856   wire        cur_n     = tx_emit ? tx_bit : cur;
          // A raw write sets the line to the written pin level. Taking it from pins_out_r one clock
          // later (line_e) keeps the pin-write unit out of the line-coder flops (slow-corner setup path).
~3546856   wire        line_e    = line_pend ? pins_out_r[ob_q] : line;
~3546856   wire        lvl_e     = line_pend ? pins_out_r[ob_q] : coder_lvl;   // coder level as the model sees it (bench only)
~3546856   wire        line_n    = (do_ins && tx_raw) ? line_e :
        `ifdef BUG_NRZI_INVERT
                                  (tx_emit ? ((tx_mode_e == 2'd2) ? (tx_bit ? ~line_e : line_e) : tx_bit) : line_e);   // planted bug: toggles on 1
        `else
~3546856                           (tx_emit ? ((tx_mode_e == 2'd2) ? (tx_bit ? line_e : ~line_e) : tx_bit) : line_e);
        `endif
~000016   wire [16:0] tgt_n     = {1'b0, clkdiv} + {16'd0, stretch_n};
~000017   wire [16:0] half_at   = (tgt_n + 17'd1) >> 1;
 039790   wire        half_n    = (div_n >= half_at);
        `ifdef BUG_MANCH_PHASE
          wire        lvl_n     = ((tx_mode_e == 2'd3) && mact_n) ? (half_n ? ~cur_n : cur_n) : line_n;   // planted bug: halves swapped
        `else
~3546856   wire        lvl_n     = ((tx_mode_e == 2'd3) && mact_n) ? (half_n ? cur_n : ~cur_n) : line_n;
        `endif
~093490   wire [2:0]  trun_inc  = (trun == 3'd7) ? 3'd7 : trun + 3'd1;
        
          // deserializer
%000000   wire        rx_takes  = do_ins && rx_take;
~3546856   wire [15:0] r_base    = rx_takes ? (rbuf >> rx_take_n) : rbuf;
~3546856   wire [4:0]  rc_base   = rx_takes ? (rcnt - rx_take_n) : rcnt;
        `ifdef BUG_DESTUFF_KEEP
          wire        r_app     = rx_sample && (rc_base < 5'd16);                    // planted bug: stuff bit kept
        `else
%000000   wire        r_app     = rx_sample && !r_stuff && (rc_base < 5'd16);
        `endif
~070352   wire [2:0]  rrun_inc  = (rrun == 3'd7) ? 3'd7 : rrun + 3'd1;
        
          // effective pin outputs: the coder owns OUT_BASE (and OUT_BASE+1 for a differential pair)
~000110   wire [15:0] cm0 = 16'd1 << out_base;
~001529   wire [15:0] cm1 = tx_diff_e ? (16'd1 << (out_base + 4'd1)) : 16'd0;
          // the coder owns its pins from its first bit until a raw pin write (so SET can make USB SE0 or J)
~256819   wire [15:0] pins_out_c = (tx_on && coder_own) ? ((pins_out_r & ~(cm0 | cm1)) | (coder_lvl ? cm0 : cm1)) : pins_out_r;
        
          // Output phase (OUT_PHASE). The pins take the new values only when the divider is half a tick past the
          // instruction. With RX_SYNC the ticks sit mid-bit, so this is the bit boundary of the received clock: a
          // receiver can answer in a bit slot (CAN ACK) from the slot's start. Off (the default), the registers are
          // not clocked and the pins follow the engine directly, as before.
        `ifdef BUG_OUT_PHASE_EVERY_CLOCK
          wire        ph_half  = 1'b1;                                         // planted bug: no half-tick wait
        `else
 039773   wire        ph_half  = (div_cnt == {2'b0, clkdiv[15:1]});
        `endif
 000117   wire        en_pin   = !rst_n || (out_phase && (!enable || restart || ph_half));
 173227   assign pins_out = out_phase ? po_q : pins_out_c;
 164023   assign pins_dir = out_phase ? pd_q : pins_dir_r;
        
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
 039890   wire en_ins = !rst_n || restart || ev_fire || tick;                 // instruction registers
 000246   wire en_tmr = !rst_n || restart || enable;                          // timer, divider
 039171   wire en_crc = !rst_n || restart || tick || crc_load || crc_busy;    // CRC unit
 000199   wire en_txc = !rst_n || restart || ev_fire || tx_on || line_pend || (coder_lvl != line);   // TX coder
 000197   wire en_rxc = !rst_n || restart || ev_fire || rx_code;              // RX decoder
 000228   wire en_buf = !rst_n || (HAS_PBUF && (restart || bmoved || bmoved2 || (exec && (op == OP_MEM)))); // packet buffer pointer
 225250   wire gclk_ins, gclk_tmr, gclk_crc, gclk_txc, gclk_rxc, gclk_buf, gclk_pin;
          pemu_cg u_cg_ins (.clk(clk), .en(en_ins), .gclk(gclk_ins));
          pemu_cg u_cg_tmr (.clk(clk), .en(en_tmr), .gclk(gclk_tmr));
          pemu_cg u_cg_crc (.clk(clk), .en(en_crc), .gclk(gclk_crc));
          pemu_cg u_cg_txc (.clk(clk), .en(en_txc), .gclk(gclk_txc));
          pemu_cg u_cg_rxc (.clk(clk), .en(en_rxc), .gclk(gclk_rxc));
          pemu_cg u_cg_buf (.clk(clk), .en(en_buf), .gclk(gclk_buf));
          pemu_cg u_cg_pin (.clk(clk), .en(en_pin), .gclk(gclk_pin));
        
          // always clocked: four 1-bit flags
 3546748   always @(posedge clk) begin
 000540     if (!rst_n) begin
 000540       ev_last   <= 1'b0;
 000540       ev_arm    <= 1'b0;
 000540       line_pend <= 1'b0;
 000540       rx_lvl    <= 1'b0;
 000069     end else if (restart) begin
 000069       ev_last   <= pins_in[ev_pin];
 000069       ev_arm    <= 1'b1;
 000069       line_pend <= 1'b0;
 000069       rx_lvl    <= rx_s;
 3546124     end else if (ev_fire) begin
 000015       ev_last   <= pins_in[ev_pin];
        `ifndef BUG_EVENT_NO_ONESHOT
 000015       ev_arm    <= 1'b0;          // one-shot: the vector code re-arms with SET EVENT, 1
        `endif
 000015       line_pend <= 1'b0;
 000015       rx_lvl    <= rx_s;
 3546124     end else begin
 3546124       ev_last   <= pins_in[ev_pin];
 3546124       rx_lvl    <= rx_s;
 3546124       line_pend <= do_ins && tx_raw;
~3546124       if (do_ins && tx_raw) ob_q <= out_base;
 3546059       if (do_ins && ev_arm_wr) ev_arm <= ev_arm_val;
            end
          end
        
          // instruction registers: change only on reset, restart, an event or a tick
~163087   always @(posedge gclk_ins) if (`PEMU_CG_ON(en_ins)) begin
 000540     if (!rst_n) begin
 000540       pc          <= 6'd0;
 000540       x           <= 16'd0;
 000540       y           <= 16'd0;
 000540       osr         <= 16'd0;
 000540       osr_cnt     <= 5'd16;
 000540       isr         <= 16'd0;
 000540       isr_cnt     <= 5'd0;
 000540       dly         <= 3'd0;
 000540       last_pins   <= 16'd0;
 000540       irq_waiting <= 1'b0;
 000540       stall_q     <= 1'b0;
 000540       pins_out_r  <= 16'd0;
 000540       pins_dir_r  <= 16'd0;
 000069     end else if (restart) begin
 000069       pc          <= start_pc;
 000069       x           <= 16'd0;
 000069       y           <= 16'd0;
 000069       osr         <= 16'd0;
 000069       osr_cnt     <= 5'd16;
 000069       isr         <= 16'd0;
 000069       isr_cnt     <= 5'd0;
 000069       dly         <= 3'd0;
 000069       last_pins   <= pins_in;
 000069       irq_waiting <= 1'b0;
 000069       stall_q     <= 1'b0;
 000069       pins_dir_r  <= own;
 000015     end else if (ev_fire) begin
              // pin-event vector: resynchronise to the vector, like a restart that keeps the data
 000015       pc          <= ev_pc;
 000015       isr         <= 16'd0;
 000015       isr_cnt     <= 5'd0;
 000015       dly         <= 3'd0;
 000015       irq_waiting <= 1'b0;
 000015       stall_q     <= 1'b0;
 000015       last_pins   <= pins_in;
~162463     end else if (tick) begin
 162463       last_pins <= pins_in;
 146725       if (dly != 3'd0) begin
 015738         dly <= dly - 3'd1;
 146725       end else begin
        `ifdef BUG_SIDE_ONLY_ON_DONE
                if (done) pins_out_r <= nx_pout;                               // planted bug: side-set lost while stalled
        `else
 146725         pins_out_r  <= nx_pout;
        `endif
 146725         irq_waiting <= nx_irq_waiting;
 146725         stall_q     <= !done;
 146725         pins_dir_r  <= nx_pdir;                // equals side_pdir while stalled: direction writes only come with done
 126636         if (done) begin
 020089           pc       <= nx_pc;
 020089           x        <= nx_x;
 020089           y        <= nx_y;
 020089           osr      <= nx_osr;
 020089           osr_cnt  <= nx_osr_cnt;
 020089           isr      <= nx_isr;
 020089           isr_cnt  <= nx_isr_cnt;
        `ifdef BUG_DELAY_EXTRA
                  dly      <= (dly_field != 3'd0) ? dly_field + 3'd1 : 3'd0;  // planted bug: one tick too long
        `else
 020089           dly      <= dly_field;
        `endif
                end
              end
            end
          end
        
          // timer (counts clocks while enabled) and tick divider
~225250   always @(posedge gclk_tmr) if (`PEMU_CG_ON(en_tmr)) begin
 000540     if (!rst_n) begin
 000540       timer   <= 16'd0;
 000540       div_cnt <= 17'd0;
 000540       fracc   <= 4'd0;
 000540       stretch <= 1'b0;
 000069     end else if (restart) begin
 000069       timer   <= 16'd0;
 000069       div_cnt <= div_n;         // = CLKDIV: first instruction runs on the next clock
 000069       fracc   <= 4'd0;
 000069       stretch <= 1'b0;
 224626     end else if (ev_fire) begin
~000015       if (timer != 16'hFFFF) timer <= timer + 16'd1;
 000015       div_cnt <= div_n;         // CLKDIV (next clock), or mid-bit with clock recovery
 224626     end else begin
 224626       div_cnt <= div_n;
 224626       stretch <= stretch_n;
 162463       if (tick) fracc <= frac_sum[3:0];
~224626       if (enable) begin
 000140         if (mark)                   timer <= 16'd1;     // timer = clocks elapsed since MARK
~224486         else if (timer != 16'hFFFF) timer <= timer + 16'd1;
              end
            end
          end
        
          // CRC unit
~164288   always @(posedge gclk_crc) if (`PEMU_CG_ON(en_crc)) begin
 000540     if (!rst_n) begin
 000540       crc     <= 32'd0;
 000540       crc_buf <= 16'd0;
 000540       crc_n   <= 5'd0;
 000069     end else if (restart) begin
 000069       crc_buf <= 16'd0;
 000069       crc_n   <= 5'd0;
 163664     end else if (ev_fire) begin
 000014       if (crc_busy) begin
 000001         crc     <= crc_step;
 000001         crc_buf <= crc_buf >> 1;
 000001         crc_n   <= crc_n - 5'd1;
              end
 163664     end else begin
 000309       if (crc_load) begin
 000309         crc_buf <= crc_load_bits;
 000309         crc_n   <= crc_load_n;
 161353       end else if (crc_busy) begin
 002002         crc     <= crc_step;
 002002         crc_buf <= crc_buf >> 1;
 002002         crc_n   <= crc_n - 5'd1;
              end
 144143       if (tick && (dly == 3'd0) && done && !crc_load && !crc_busy) crc <= nx_crc;
            end
          end
        
          // TX line coder (serializer)
~093382   always @(posedge gclk_txc) if (`PEMU_CG_ON(en_txc)) begin
 000540     if (!rst_n) begin
 000540       coder_own <= 1'b0;
 000540       cbuf      <= 16'd0;
 000540       ccnt      <= 5'd0;
 000540       cur       <= 1'b0;
 000540       mact      <= 1'b0;
 000540       line      <= 1'b0;
 000540       trun      <= 3'd0;
 000540       tlast     <= 1'b0;
 000540       coder_lvl <= 1'b0;
 000069     end else if (restart) begin
 000069       coder_own <= 1'b0;
 000069       cbuf      <= 16'd0;
 000069       ccnt      <= 5'd0;
 000069       mact      <= 1'b0;
 000069       cur       <= 1'b0;
 000069       line      <= pins_out_r[out_base];
 000069       coder_lvl <= pins_out_r[out_base];
 000069       trun      <= 3'd0;
 000069       tlast     <= 1'b0;
 092758     end else if (ev_fire) begin
 000015       cbuf      <= 16'd0;         // both line coders restart
 000015       ccnt      <= 5'd0;
 000015       mact      <= 1'b0;
 000015       coder_own <= 1'b0;
 000015       line      <= line_e;
 000015       coder_lvl <= line_e;
 000015       trun      <= 3'd0;
 000015       tlast     <= 1'b0;
 092758     end else begin
%000000       if (do_ins && tx_raw) coder_own <= 1'b0;
~092758       else if (tx_emit)     coder_own <= 1'b1;
 092758       cbuf      <= cbuf_n;
 092758       ccnt      <= ccnt_n;
 092758       mact      <= mact_n;
 092758       cur       <= cur_n;
 092758       line      <= line_n;
 092758       coder_lvl <= lvl_n;
%000000       if (do_ins && tx_raw) begin
%000000         trun  <= 3'd0;
%000000         tlast <= 1'b0;
~092758       end else if (tx_emit) begin
%000000         trun  <= ((tx_bit == tlast) && (trun != 3'd0)) ? trun_inc : 3'd1;
%000000         tlast <= tx_bit;
              end
            end
          end
        
          // RX line coder (deserializer)
~070244   always @(posedge gclk_rxc) if (`PEMU_CG_ON(en_rxc)) begin
 000540     if (!rst_n) begin
 000540       rbuf  <= 16'd0;
 000540       rcnt  <= 5'd0;
 000540       rprev <= 1'b0;
 000540       rrun  <= 3'd0;
 000540       rlast <= 1'b0;
 000069     end else if (restart) begin
 000069       rbuf  <= 16'd0;
 000069       rcnt  <= 5'd0;
 000069       rprev <= rx_s;
 000069       rrun  <= 3'd0;
 000069       rlast <= 1'b0;
 069620     end else if (ev_fire) begin
~000015       rbuf  <= (manch_rx && rx_sample) ? {15'd0, rx_s} : 16'd0;   // Manchester: the edge is the first bit
~000015       rcnt  <= (manch_rx && rx_sample) ? 5'd1 : 5'd0;
 000015       rprev <= rx_lvl;        // level before the edge, for NRZI decoding of the first bit
 000015       rrun  <= 3'd0;
 000015       rlast <= 1'b0;
 069620     end else begin
~069620       rbuf <= r_app ? (r_base | ({15'd0, rx_d} << rc_base)) : r_base;
              // end of a Manchester frame: a word in progress (bits waiting, or bits already in the ISR) is
              // completed with zeros (the bits above rcnt are 0)
~069620       rcnt <= r_app ? (rc_base + 5'd1) : ((rx_lost && ((rc_base != 5'd0) || (isr_cnt != 5'd0))) ? 5'd16 : rc_base);
%000000       if (rx_sample) begin
%000000         rprev <= rx_s;
%000000         rlast <= rx_d;
%000000         rrun  <= manch_rx ? 3'd0 : (((rx_d == rlast) && (rrun != 3'd0)) ? rrun_inc : 3'd1);
~069620       end else if (manch_rx && rx_code && tick) begin
%000000         rrun  <= rrun_inc;    // Manchester receive: a bit time without a mid-bit edge
              end
            end
          end
        
          // packet buffer pointer: clocked only around MEM instructions
          // output phase registers: clocked only with OUT_PHASE (see above)
~122298   always @(posedge gclk_pin) if (`PEMU_CG_ON(en_pin)) begin
 121758     if (!rst_n) begin
 000540       po_q <= 16'd0;
 000540       pd_q <= 16'd0;
 121758     end else begin
 121758       po_q <= pins_out_c;
 121758       pd_q <= pins_dir_r;
            end
          end
        
~001149   always @(posedge gclk_buf) if (`PEMU_CG_ON(en_buf)) begin
 000609     if (!rst_n || restart) begin
 000609       bptr    <= 6'd0;
 000609       bmoved  <= 1'b1;
 000609       bmoved2 <= 1'b1;
 000609       buf_act <= 1'b0;
 000540     end else begin
 000540       bmoved2 <= bmoved;
 000022       if (mem_ins && (arg[7:6] == 2'd2)) bptr <= arg[5:0];
 000478       else if (mem_ins && !arg[7])       bptr <= bptr + 6'd1;     // read and write step the pointer
 000540       bmoved <= mem_ins && (arg[7:6] != 2'd3);
 000460       if (HAS_PBUF && exec && (op == OP_MEM)) buf_act <= 1'b1;                // asked for on the first try
            end
          end
        `undef PEMU_CG_ON
        
        endmodule
        
