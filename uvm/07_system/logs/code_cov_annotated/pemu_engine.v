//      // verilator_coverage annotation
        /*
         * Copyright (c) 2026 The PEMU team
         * SPDX-License-Identifier: Apache-2.0
         */
        
        `default_nettype none
        
        // One PEMU protocol engine. See docs/src/02_instruction_set.md for the instruction set.
        // Executes one instruction per tick (tick = every clkdiv+1 clocks).
        module pemu_engine #(
            parameter FIFO_DEPTH     = 4,   // words in each of the TX and RX FIFOs
            parameter HAS_PBUF       = 1,   // 0: MEM instructions are NOPs and the buffer port is idle
            parameter HAS_LINE_CODER = 1,   // 0: no NRZI, Manchester, bit stuffing or differential pair
            parameter HAS_CRC        = 1    // 0: no CRC unit, CRC reads return 0
        ) (
 9177260     input  wire        clk,
~000144     input  wire        rst_n,
        
            // control from the host
 000053     input  wire        enable,
 000055     input  wire        restart,
 000055     input  wire        fifo_clear,
        
            // configuration
~000025     input  wire [15:0] clkdiv,
~000009     input  wire [3:0]  clkfrac,      // fractional divider: average tick period = CLKDIV + 1 + CLKFRAC/16 clocks
~000145     input  wire [7:0]  wrap_top,
~000021     input  wire [7:0]  wrap_bot,
~000002     input  wire [7:0]  start_pc,
%000000     input  wire        tmr_tick,     // 1: the timer counts ticks, 0: clocks
~000018     input  wire [3:0]  out_base,
~000004     input  wire [4:0]  out_count,
~000001     input  wire        out_phase,    // pins change half a tick after the instruction (bit boundary with RX_SYNC)
%000000     input  wire        rel_start,    // restart releases the owned pins (open-drain buses) instead of driving them
~000014     input  wire [3:0]  set_base,
~000018     input  wire [2:0]  set_count,
~000009     input  wire [3:0]  side_base,
~000009     input  wire [1:0]  side_count,
~000002     input  wire        side_dir,     // 1: side-set drives pin directions (open-drain clocks)
~000014     input  wire [3:0]  in_base,
~000007     input  wire [3:0]  jmp_pin,
~000022     input  wire [13:0] shiftcfg,
~000008     input  wire [31:0] poly,
~000016     input  wire [15:0] own,          // owned pins: they become outputs on restart (unless rel_start)
~000009     input  wire        ev_en,        // pin-event vector: when pin ev_pin changes to level ev_pol,
~000006     input  wire        ev_pol,       //   the engine jumps to ev_pc from any state (waits, delays,
~000008     input  wire [3:0]  ev_pin,       //   stalls), dropping partial ISR bits; registers, OSR and
~000006     input  wire [7:0]  ev_pc,        //   FIFOs are kept; one-shot, re-armed by SET EVENT, 1
%000000     input  wire [1:0]  ev_src,       // event: 0 pin, 1 time-out (timer >= Y, Y not 0), 2 stuffing violation, 3 pin or time-out
            // line coder (SETCFG[15:7])
~000011     input  wire [1:0]  tx_mode,      // 0 off (OUT PINS writes pins), 1 serial, 2 NRZI, 3 Manchester
~000006     input  wire        tx_diff,      // also drive pin OUT_BASE+1 with the complement
~000008     input  wire [2:0]  stuff_n,      // 0 off, else bit stuffing after N bits (TX) / destuffing (RX)
~000003     input  wire        stuff_any,    // 1: N equal bits (CAN rule), 0: N ones (USB rule)
~000007     input  wire        rx_sync,      // re-align the divider to mid-bit on transitions of IN_BASE
~000007     input  wire        rx_code,      // IN PINS reads the RX deserializer
%000000     input  wire        rx_nrzi,      // NRZI-decode received bits (also implied by tx_mode = 2)
        
            // program memory (synchronous read: instr is the word at the fetch_pc of the previous clock)
 008560     output wire [7:0]  fetch_pc,     // the PC after the coming edge, or the pointer for MEM on the own memory
 137152     output wire        fetch_en,     // the PC can change at the next edge: read the program memory
 000156     output wire        own_we,       // MEM WRITE OWN: write buf_wdata at fetch_pc
 000312     output wire        own_acc,      // MEM READ / WRITE OWN uses the memory this clock
 005802     input  wire [15:0] instr,
~008560     output wire [7:0]  dbg_pc,
        
            // pins
~667552     input  wire [15:0] pins_in,
~002148     output wire [15:0] pins_out,
~000406     output wire [15:0] pins_dir,
        
            // shared IRQ flags
~000084     input  wire [7:0]  irq_in,
~000025     output reg  [7:0]  irq_set,
~000001     output reg  [7:0]  irq_clr,
        
            // host side of the FIFOs
 000404     input  wire        tx_push,
 050408     input  wire [15:0] tx_wdata,
 000020     output wire        tx_full,
~000404     output wire [3:0]  tx_level,     // words waiting in each FIFO
~000427     output wire [3:0]  rx_level,
 000427     input  wire        rx_pop,
 000138     output wire [15:0] rx_rdata,
 000318     output wire        rx_empty,
        
            // packet buffer: the program memory of the partner engine, lent while that engine is stopped
~000385     output wire [7:0]  buf_addr,     // word address (the pointer)
 000304     output wire        buf_we,       // MEM WRITE completes this clock
 000637     output wire [15:0] buf_wdata,
~000006     output reg         buf_act,      // a MEM instruction ran since restart: ask for the partner's memory
 000990     output wire        buf_rd,       // the pointer moved: the lent memory must read the new word
 000382     input  wire        buf_ok,       // the partner's memory takes buf_addr / buf_we this clock
 000382     input  wire        buf_rvalid,   // buf_q (the top level's capture of the partner's memory output) is
                                             //   the word at buf_addr if the pointer has not moved for two clocks
 000109     input  wire [15:0] buf_q,
        
            // debug / status
 001913     output wire [15:0] dbg_x,
~000996     output wire [31:0] dbg_crc,
 003384     output wire        stalled,
 005132     output wire        dly_pending
        );
        
          // optional units: a unit left out sees a constant configuration and is pruned by synthesis
~000144   wire [1:0]  tx_mode_e = (HAS_LINE_CODER || (tx_mode == 2'd0)) ? tx_mode : 2'd1;
~000144   wire [2:0]  stuff_n_e = HAS_LINE_CODER ? stuff_n : 3'd0;
~000144   wire        rx_nrzi_e = HAS_LINE_CODER ? rx_nrzi : 1'b0;
~000144   wire        tx_diff_e = HAS_LINE_CODER ? tx_diff : 1'b0;
~000144   wire [31:0] poly_e    = HAS_CRC ? poly : 32'd0;
        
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
          localparam OP_FAR  = 4'd12;      // jump or call to any word
          localparam OP_ALU  = 4'd13;
          localparam OP_JX   = 4'd14;      // RET and more jump conditions
        
~000022   wire       out_right  = shiftcfg[0];
~000015   wire       in_right   = shiftcfg[1];
~000008   wire       autopull   = shiftcfg[2];
~000005   wire       autopush   = shiftcfg[3];
~001439   wire [4:0] pull_th    = (shiftcfg[7:4] == 4'd0) ? 5'd16 : {1'b0, shiftcfg[7:4]};
~001490   wire [4:0] push_th    = (shiftcfg[11:8] == 4'd0) ? 5'd16 : {1'b0, shiftcfg[11:8]};
~000005   wire       crc_on_out = HAS_CRC && shiftcfg[12];
~000003   wire       crc_on_in  = HAS_CRC && shiftcfg[13];
        
 005802   wire [3:0] op   = instr[15:12];
 003046   wire [2:0] ds   = instr[11:9];
 005615   wire [8:0] arg  = instr[8:0];
 005751   wire [4:0] nbit = {1'b0, arg[3:0]} + 5'd1;   // 1..16 for IN / OUT
          // nbit ones (bit k set when arg[3:0] >= k): decoded from the field, no adder in front
~005916   reg  [15:0] nmask;
          integer     nk;
 002304   always @* for (nk = 0; nk < 16; nk = nk + 1) nmask[nk] = (arg[3:0] >= nk);
        
          // ------------------------------------------------------------------
          // state
          // ------------------------------------------------------------------
~008560   reg [7:0]  pc;
%000000   reg [7:0]  link;                 // return address of CALL
 000006   reg        flag;                 // carry, borrow or bit test of the arithmetic instructions
%000000   reg [1:0]  xt;                   // tick source: 0 divider, 1 rising, 2 falling, 3 both edges of JMP_PIN
 001951   reg        jp_q;                 // JMP_PIN at the previous clock
 000078   reg        tmo_q;                // the timer had reached Y
 000020   reg        viol_q;               // a stuffed bit had the wrong value
 000312   reg        mbusy;                // the own memory was used for data in the previous clock: instr is not an instruction
 000156   reg        mread;                // ... for MEM READ OWN: instr is the word for the OSR
 001913   reg [15:0] x;
 000295   reg [15:0] y;
 000692   reg [15:0] osr;
 000845   reg [4:0]  osr_cnt;
 000637   reg [15:0] isr;
 000607   reg [4:0]  isr_cnt;
 012786   reg [2:0]  dly;
~1104308   reg [16:0] div_cnt;              // 17 bits: a stretched period of the largest divider still fits
 004440   reg [3:0]  fracc;                // fractional divider accumulator
 002411   reg        stretch;              // this tick period is one clock longer
 000034   reg        coder_own;            // the line coder drives its pins (until a raw pin write)
 611069   reg [15:0] timer;
~000996   reg [31:0] crc;
 000840   reg [15:0] crc_buf;
 001964   reg [4:0]  crc_n;
~034816   reg [15:0] last_pins;
%000000   reg        irq_waiting;
 003384   reg        stall_q;
 006088   reg        ev_last;              // event pin level at the previous clock
 000092   reg        ev_arm;               // event vector armed (one-shot)
~000513   reg [15:0] pins_out_r;           // pin values written by instructions and side-set
~000406   reg [15:0] pins_dir_r;           // pin directions written by instructions and side-set
~000006   reg [15:0] po_q, pd_q;           // pin values and directions as driven, with OUT_PHASE
~000385   reg [7:0]  bptr;                 // packet buffer pointer
 000990   reg        bmoved;               // the pointer changed at the last clock edge: buf_q is not yet its word
 000990   reg        bmoved2;              // ... or at the edge before (the top level captures the word one clock later)
          // TX line coder: serializer
 000860   reg [15:0] cbuf;                 // bits waiting, next bit in bit 0
 001955   reg [4:0]  ccnt;
 000912   reg        cur;                  // bit being sent (Manchester)
 000034   reg        mact;                 // a coded bit period is in progress
 000975   reg        line;                 // line level (NRZI state / idle level)
 001169   reg [2:0]  trun;                 // run length of equal transmitted bits
 000912   reg        tlast;
 002194   reg        coder_lvl;            // registered coder output
 000073   reg        line_pend;            // a raw pin write just set the line: its level is pins_out_r[ob_q]
~000009   reg  [3:0] ob_q;                 // OUT_BASE of that raw write (OUT_BASE may change in the next clock)
          // RX line coder: deserializer
 000512   reg [15:0] rbuf;                 // received bits, first in bit 0
 004139   reg [4:0]  rcnt;
 001733   reg        rprev;                // previous sample (NRZI decode)
 001229   reg [2:0]  rrun;
 001640   reg        rlast;
 006336   reg        rx_lvl;               // IN_BASE level at the previous clock (clock recovery)
        
          assign dbg_pc      = pc;
          assign dbg_x       = x;
          assign dbg_crc     = crc;
          assign stalled     = stall_q;
          assign dly_pending = (dly != 3'd0);
        
 000449   wire crc_busy = (crc_n != 5'd0);
        
          // ------------------------------------------------------------------
          // FIFOs
          // ------------------------------------------------------------------
 000152   wire [15:0] tx_head;
 000480   wire        tx_empty;
 000134   wire        rx_full;
 000404   reg         tx_pop_eng;
 000427   reg         rx_push_eng;
 000223   reg  [15:0] rx_wdata_eng;
        
          pemu_fifo #(.DEPTH(FIFO_DEPTH)) u_txf (
              .clk(clk), .rst_n(rst_n), .clear(fifo_clear),
              .push(tx_push), .din(tx_wdata),
              .pop(tx_pop_eng), .dout(tx_head),
              .full(tx_full), .empty(tx_empty), .level(tx_level)
          );
        
          pemu_fifo #(.DEPTH(FIFO_DEPTH)) u_rxf (
              .clk(clk), .rst_n(rst_n), .clear(fifo_clear),
              .push(rx_push_eng), .din(rx_wdata_eng),
              .pop(rx_pop), .dout(rx_rdata),
              .full(rx_full), .empty(rx_empty), .level(rx_level)
          );
        
          // ------------------------------------------------------------------
          // helpers
          // ------------------------------------------------------------------
 7800309   function [15:0] rev16;
            input [15:0] v;
 7800309     integer k;
 7800309     begin
 124804944       for (k = 0; k < 16; k = k + 1) rev16[k] = v[15-k];
            end
          endfunction
        
          // n ones from bit 0 up (all ones for n >= 16), as a thermometer code: bit k is (n > k).
          // Sixteen small comparators instead of a shifter and a subtractor.
 309974   function [15:0] lowmask;
            input [4:0] n;
 309974     integer k;
 309974     begin
 4959584       for (k = 0; k < 16; k = k + 1) lowmask[k] = (n > k);
            end
          endfunction
        
          // rotate left: the upper half of {v, v} shifted left (no 16 - s subtractor)
 619948   function [15:0] rotl16;
            input [15:0] v;
            input [3:0]  s;
 619948     reg   [31:0] d;
 619948     begin
 619948       d      = {v, v} << s;
 619948       rotl16 = d[31:16];
            end
          endfunction
        
          // write the low n bits of val into vec starting at position base (wrapping):
          // rotate the value and a mask of n ones by base, then merge
 309974   function [15:0] put_bits;
            input [15:0] vec;
            input [15:0] val;
            input [3:0]  base;
            input [4:0]  n;
 309974     reg   [15:0] m;
 309974     begin
 309974       m        = rotl16(lowmask(n), base);
 309974       put_bits = (vec & ~m) | (rotl16(val, base) & m);
            end
          endfunction
        
          // pins rotated so that bit 0 is pin in_base
~667552   wire [31:0] pins_dbl = {pins_in, pins_in};
 529457   wire [15:0] pins_rot = pins_dbl[{1'b0, in_base} +: 16];
        
        `ifdef BUG_NO_PULL_JUSTIFY
          wire [15:0] pull_word = tx_head;                                       // planted bug: no justification
        `else
 7628029   wire [15:0] pull_word = out_right ? tx_head : (tx_head << (5'd16 - pull_th));
        `endif
        
          // ------------------------------------------------------------------
          // tick generation
          // ------------------------------------------------------------------
~002434   wire [16:0] tgt   = {1'b0, clkdiv} + {16'd0, stretch};   // last count of this tick period
 001951   wire jp    = pins_in[jmp_pin];
 137062   wire div_end = (div_cnt == tgt);
 136920   wire tick  = enable && ((xt == 2'd0) ? div_end : ((jp != jp_q) && (jp ? xt[0] : xt[1])));
 004442   wire [4:0]  frac_sum  = {1'b0, fracc} + {1'b0, clkfrac};
 9177349   wire        stretch_n = restart ? 1'b0 : (tick ? frac_sum[4] : stretch);
        `ifdef BUG_EVENT_LEVEL
          wire ev_pin_hit = (pins_in[ev_pin] == ev_pol);                                   // planted bug: level, not edge
        `else
 005968   wire ev_pin_hit = (pins_in[ev_pin] == ev_pol) && (ev_last != ev_pol);
        `endif
 005968   wire ev_hit  = (((ev_src == 2'd0) || (ev_src == 2'd3)) && ev_pin_hit) || (ev_src[0] && tmo_q) ||
                         ((ev_src == 2'd2) && viol_q);
 000049   wire ev_fire = enable && ev_en && ev_arm && ev_hit;
          // A stuffing violation keeps the time base, so the bits after it are sampled where they would have been;
          // a pin edge or a time-out goes back to the divider and runs the vector on the next clock.
%000000   wire ev_keep = (ev_src == 2'd2);
        `ifdef BUG_OWN_MEM_NO_WAIT
          wire exec  = tick && (dly == 3'd0) && !restart && !ev_fire;                      // planted bug: runs the data word
        `else
 115233   wire exec  = tick && (dly == 3'd0) && !restart && !ev_fire && !mbusy;
        `endif
        
          // ---------------- line coder (combinational part) ----------------
~000016   wire        tx_on     = (tx_mode_e != 2'd0);
        `ifdef BUG_STUFF_LATE
          wire        stuff_due = (stuff_n_e != 3'd0) && (trun == stuff_n_e + 3'd1) && (stuff_any || tlast);   // planted bug
        `else
 000063   wire        stuff_due = (stuff_n_e != 3'd0) && (trun == stuff_n_e) && (stuff_any || tlast);
        `endif
 003986   wire        tx_emit   = tick && tx_on && !restart && !ev_fire && ((ccnt != 5'd0) || stuff_due);
 003923   wire        tx_pop    = tx_emit && !stuff_due;
 458133   wire        tx_bit    = stuff_due ? ~tlast : cbuf[0];
 001977   wire [4:0]  c_base    = ccnt - {4'd0, tx_pop};
          // stall compares against n = arg + 1, with the arithmetic moved onto the registers so the
          // instruction field only meets one comparator
 000751   wire [5:0]  push_k    = {1'b0, push_th} - {1'b0, isr_cnt} - 6'd1;       // IN reaches push_th when arg >= push_k
 001371   wire        push_now  = push_k[5] || ({2'd0, arg[3:0]} >= push_k);
 000488   wire        ser_full  = c_base[4] || ({1'b0, arg[3:0]} >= (5'd16 - c_base));   // c_base + n > 16
 9173481   wire [15:0] b_base    = tx_pop ? (cbuf >> 1) : cbuf;
        
 006336   wire        rx_s      = pins_in[in_base];
~000006   wire        manch_rx  = (tx_mode_e == 2'd3);
 9043811   wire        rx_d      = manch_rx ? rx_s :                                // Manchester: the level after the mid-bit edge
 8873419                           (((tx_mode_e == 2'd2) || rx_nrzi_e) ? (rx_s == rprev) : rx_s);   // NRZI: no change = 1
 000130   wire        r_stuff   = !manch_rx && (stuff_n_e != 3'd0) && (rrun == stuff_n_e) && (stuff_any || rlast);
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
 014019   wire        rx_mid    = !manch_rx || ev_fire || (rrun != 3'd0) || (div_cnt >= rx_win);
        `endif
 006251   wire        rx_resync = rx_sync && (rx_s != rx_lvl) && rx_mid;
~001452   wire [16:0] rx_reload = manch_rx ? 17'd0 : {2'b0, clkdiv[15:1]};       // Manchester: restart at the edge
 9043811   wire        rx_sample = manch_rx ? (rx_resync && rx_code && !restart)
 9043811                                    : (tick && rx_code && !restart && !ev_fire);
 000019   wire        rx_lost   = manch_rx && rx_code && (rrun >= 3'd2);           // two bit times without a mid-bit edge
        
          // side-set and delay split of the DS field
~001418   wire [2:0] side_val  = ds >> (3 - side_count);
~000144   wire [2:0] dly_mask  = 3'b111 >> side_count;
 001955   wire [2:0] dly_field = ds & dly_mask;
        
          // ------------------------------------------------------------------
          // CRC step (1 bit per clock, reflected form)
          // ------------------------------------------------------------------
          // CRC width follows the polynomial: in reflected form the top set bit of POLY is
          // bit (width - 1), so smearing it to the right gives the mask of used CRC bits.
          // crc_mask[i] = OR of poly_e[31:i], built as a chain (31 two-input ORs; POLY is configuration,
          // so the chain's depth does not matter).
~000008   wire [31:0] crc_mask;
          assign crc_mask[31] = poly_e[31];
          genvar gm;
          generate
            for (gm = 0; gm < 31; gm = gm + 1) begin : g_crc_mask
              assign crc_mask[gm] = crc_mask[gm + 1] | poly_e[gm];
            end
          endgenerate
~001058   wire [31:0] crc_step = ((crc >> 1) ^ (((crc[0] ^ crc_buf[0]) != 1'b0) ? poly_e : 32'd0)) & crc_mask;
        
          // ------------------------------------------------------------------
          // execute (combinational)
          // ------------------------------------------------------------------
 035914   reg        done;
~029297   reg [7:0]  nx_pc;
%000000   reg [7:0]  nx_link;
 000006   reg        nx_flag;
%000000   reg [1:0]  nx_xt;
          // arithmetic unit: one adder for ADD, SUB and CMP
 486243   reg [15:0] alu_a, alu_b, alu_r;
 486550   reg [16:0] alu_sum;
 005881   reg        alu_sub;
 001913   reg [15:0] nx_x, nx_y, nx_osr, nx_isr;
 000845   reg [4:0]  nx_osr_cnt, nx_isr_cnt;
~000513   reg [15:0] nx_pout, nx_pdir, side_pdir;
~000996   reg [31:0] nx_crc;
 000449   reg        crc_load;
 000248   reg [15:0] crc_load_bits;
 000403   reg [4:0]  crc_load_n;
 000001   reg        mark;
%000000   reg        nx_irq_waiting;
        
          // scratch values
 484942   reg [15:0] src_v;
 006083   reg [15:0] val;
 016477   reg [15:0] osr_s;
 019138   reg [4:0]  cnt_s;
 021763   reg [4:0]  cnt_sum;
 002246   reg [15:0] isr_s;
 002729   reg        need_crc;
 023283   reg        cond;
 009147   reg [3:0]  wpin;
 000742   reg [2:0]  mov_dst;
          // one shared pin-write unit for OUT / MOV / SET to pins or pin directions
~008955   reg [15:0] side_res;
          // shared shift datapath (OUT and IN never execute in the same tick)
 000713   reg [15:0] osr_in;               // OSR after an autopull refill (OUT)
 032501   reg [15:0] in_val;               // IN source bits, masked to n
~001795   reg [31:0] shl32;                // {16'b0, OSR or ISR} << n
~013201   reg [31:0] shr32;                // {0, OSR} or {IN bits, ISR} >> n
 002025   reg [15:0] wire_bits;            // OUT bits in the order they leave (CRC feed, serializer)
 000192   reg [15:0] push_raw;             // word to push, before right-justification
 000123   reg [4:0]  push_cnt;
          // line coder requests from the instruction being executed
 000313   reg        tx_app;               // OUT PINS appends bits to the serializer
 000154   reg [15:0] tx_app_bits;
 000185   reg [4:0]  tx_app_n;
 000073   reg        tx_raw;               // SET / MOV PINS wrote the coder pin directly
 000952   reg        rx_take;              // IN PINS takes bits from the deserializer
 000903   reg [4:0]  rx_take_n;
 000050   reg        ev_arm_wr;            // SET EVENT
 000050   reg        ev_arm_val;
 001825   reg        pw_en;
 000698   reg        pw_dir;
 001560   reg [15:0] pw_val;
 001388   reg [15:0] out_val;              // OUT value, for the pin-write unit
 485231   reg [15:0] mov_val;              // MOV value, for the pin-write unit
 000820   reg [3:0]  pw_base;
~002160   reg [4:0]  pw_n;
        
 9177404   always @* begin
 9177404     done           = 1'b0;
        `ifdef BUG_WRAP_IGNORED
            nx_pc          = pc + 8'd1;                                          // planted bug: no wrap
        `else
 9177404     nx_pc          = (pc == wrap_top) ? wrap_bot : pc + 8'd1;
        `endif
 9177404     nx_link        = link;
 9177404     nx_flag        = flag;
 9177404     nx_xt          = xt;
 9177404     nx_x           = x;
 9177404     nx_y           = y;
 9177404     nx_osr         = osr;
 9177404     nx_osr_cnt     = osr_cnt;
 9177404     nx_isr         = isr;
 9177404     nx_isr_cnt     = isr_cnt;
 9177404     nx_pout        = pins_out_r;
 9177404     nx_pdir        = pins_dir_r;
 9177404     side_pdir      = pins_dir_r;
 9177404     nx_crc         = crc;
 9177404     crc_load       = 1'b0;
 9177404     crc_load_bits  = 16'd0;
 9177404     crc_load_n     = 5'd0;
 9177404     mark           = 1'b0;
 9177404     nx_irq_waiting = irq_waiting;
 9177404     side_res       = 16'd0;
 9177404     tx_app         = 1'b0;
 9177404     tx_app_bits    = 16'd0;
 9177404     tx_app_n       = 5'd0;
 9177404     tx_raw         = 1'b0;
 9177404     rx_take        = 1'b0;
 9177404     rx_take_n      = 5'd0;
 9177404     ev_arm_wr      = 1'b0;
 9177404     ev_arm_val     = 1'b0;
 9177404     pw_en          = 1'b0;
 9177404     pw_dir         = 1'b0;
 9177404     pw_val         = 16'd0;
 9177404     pw_base        = 4'd0;
 9177404     pw_n           = 5'd0;
 9177404     irq_set        = 8'd0;
 9177404     irq_clr        = 8'd0;
 9177404     tx_pop_eng     = 1'b0;
 9177404     rx_push_eng    = 1'b0;
 9177404     rx_wdata_eng   = 16'd0;
 9177404     src_v          = 16'd0;
 9177404     val            = 16'd0;
 9177404     osr_s          = osr;
 9177404     cnt_s          = osr_cnt;
 9177404     cnt_sum        = 5'd0;
 9177404     isr_s          = isr;
 9177404     need_crc       = 1'b0;
 9177404     cond           = 1'b0;
 9177404     wpin           = 4'd0;
 9177404     mov_dst        = 3'd0;
        
            // common source selector for IN and MOV
 9177404     case (((op == OP_MOV) || (op == OP_ALU)) ? arg[2:0] : arg[8:6])
 7009610       3'd0: src_v = pins_rot;
 407254       3'd1: src_v = x;
 604003       3'd2: src_v = y;
 178772       3'd3: src_v = 16'd0;
 234843       3'd4: src_v = timer;
 696942       3'd5: src_v = crc[15:0];
 022392       3'd6: src_v = isr;
 023588       3'd7: src_v = osr;
            endcase
        
            // ---- shared datapath, computed once for the current instruction ----
 9177404     osr_in    = (autopull && (osr_cnt >= pull_th)) ? pull_word : osr;
 9177404     in_val    = ((rx_code && (arg[8:6] == 3'd0)) ? rbuf : src_v) & nmask;
            // shift by nbit = arg + 1 as a fixed 1-bit shift then a shift by arg: the shifter's
            // select lines come straight from the instruction field, not through an adder
 9177404     shl32     = {15'd0, (op == OP_OUT) ? osr_in : isr, 1'b0} << arg[3:0];
 9177404     shr32     = {1'b0, ((op == OP_OUT) ? {16'd0, osr_in} : {in_val, isr}) >> 1} >> arg[3:0];
 9177404     wire_bits = out_right ? (osr_in & nmask) : (rev16(osr_in) & nmask);
 9177404     out_val   = out_right ? (osr_in & nmask) : shl32[31:16];
 9177404     case (arg[5:4])
 280201       2'd1:    mov_val = ~src_v;
 015226       2'd3:    mov_val = (arg[2:0] == 3'd6) ? {11'd0, isr_cnt} : (arg[2:0] == 3'd7) ? {11'd0, osr_cnt} :
 004029                          (arg[2:0] == 3'd3) ? {8'd0, irq_in} : src_v;
 172280       2'd2:    mov_val = rev16(src_v);
 8709697       default: mov_val = src_v;
            endcase
 9177404     push_raw  = 16'd0;
 9177404     push_cnt  = 5'd0;
 9177404     alu_a     = arg[5] ? y : x;
 9177404     alu_b     = arg[4] ? {12'd0, arg[3:0]} : src_v;
 9177404     alu_sub   = (arg[8:6] != 3'd0);
 9177404     alu_sum   = {1'b0, alu_a} + {1'b0, alu_b ^ {16{alu_sub}}} + {16'd0, alu_sub};
 9177404     case (arg[8:6])
 604164       3'd2:    alu_r = alu_a & alu_b;
 172004       3'd3:    alu_r = alu_a | alu_b;
 241730       3'd4:    alu_r = alu_a ^ alu_b;
 023755       3'd6:    alu_r = {1'b0, alu_b[15:1]};
 8135751       default: alu_r = alu_sum[15:0];
            endcase
        
 8869255     if (exec) begin
              // side-set is applied every time the instruction is tried
 308149       side_res = put_bits(side_dir ? pins_dir_r : pins_out_r, {13'd0, side_val}, side_base, {3'd0, side_count});
 305144       if (side_dir) side_pdir = side_res;
 305144       else          nx_pout   = side_res;
 308149       nx_pdir = side_pdir;
        
 308149       case (op)
                // ------------------------------------------------------------
 032427         OP_JMP: begin
 032427           done = 1'b1;
 032427           case (arg[8:6])
 026360             3'd0: cond = 1'b1;
 000666             3'd1: cond = (x == 16'd0);
        `ifdef BUG_XDEC_BEFORE_TEST
                    3'd2: begin cond = (x != 16'd1); nx_x = x - 16'd1; end   // planted bug: tests the decremented value
        `else
 003394             3'd2: begin cond = (x != 16'd0); nx_x = x - 16'd1; end
        `endif
 000028             3'd3: cond = (y == 16'd0);
 000527             3'd4: begin cond = (y != 16'd0); nx_y = y - 16'd1; end
 000029             3'd5: cond = (x != y);
 001102             3'd6: cond = pins_in[jmp_pin];
        `ifdef BUG_OSRE_COND
                    3'd7: cond = (osr_cnt <= pull_th);                          // planted bug: off by one
        `else
 000321             3'd7: cond = (osr_cnt < pull_th);
        `endif
                  endcase
 030521           if (cond) nx_pc = {pc[7:6], arg[5:0]};      // in the 64-word page of the jump
                end
        
                // ------------------------------------------------------------
 193183         OP_WAIT: begin
 193183           case (arg[7:6])
 012933             2'd0: begin
 012933               wpin = arg[3:0];
 012933               done = (pins_in[wpin] == arg[8]);
                    end
 016299             2'd1: begin
 016299               wpin = in_base + arg[3:0];
 016299               done = (pins_in[wpin] == arg[8]);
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
 004877         OP_IN: begin
 004877           val = in_val;                                         // pins / X / Y / ... or decoded line bits
 003865           if (in_right) isr_s = shr32[15:0];                    // (isr >> n) | (val << (16 - n))
 001012           else          isr_s = shl32[15:0] | val;              // (isr << n) | val
 004877           cnt_sum = (({1'b0, isr_cnt} + {1'b0, nbit}) > 6'd16) ? 5'd16 : isr_cnt + nbit;
 004877           need_crc = crc_on_in || (arg[8:6] == 3'd5);
%000000           if (need_crc && crc_busy) begin
%000000             done = 1'b0;
 002682           end else if (rx_code && (arg[8:6] == 3'd0) && (rcnt <= {1'b0, arg[3:0]})) begin
 002682             done = 1'b0;                              // wait for enough decoded bits
        `ifndef BUG_AUTOPUSH_NO_STALL
 002146           end else if (autopush && push_now && rx_full) begin
 000049             done = 1'b0;
        `endif
 002146           end else begin
 002146             done = 1'b1;
 001194             if (rx_code && (arg[8:6] == 3'd0)) begin
 000952               rx_take   = 1'b1;
 000952               rx_take_n = nbit;
                    end
 001831             if (crc_on_in) begin
 000315               crc_load      = 1'b1;
 000315               crc_load_bits = val;
 000315               crc_load_n    = nbit;
                    end
 002065             if (autopush && push_now) begin
 000081               rx_push_eng  = 1'b1;
 000081               push_raw     = isr_s;
 000081               push_cnt     = cnt_sum;
 000081               nx_isr       = 16'd0;
 000081               nx_isr_cnt   = 5'd0;
 002065             end else begin
 002065               nx_isr     = isr_s;
 002065               nx_isr_cnt = cnt_sum;
                    end
                  end
                end
        
                // ------------------------------------------------------------
 026314         OP_OUT: begin
 021668           if (autopull && (osr_cnt >= pull_th)) cnt_s = 5'd0;
 021089           if (out_right) begin
 005225             val   = osr_in & nmask;
 005225             osr_s = shr32[15:0];                                // osr >> n
 021089           end else begin
 021089             val   = shl32[31:16];                               // osr >> (16 - n)
 021089             osr_s = shl32[15:0];                                // osr << n
                  end
 026314           cnt_sum  = (({1'b0, cnt_s} + {1'b0, nbit}) > 6'd16) ? 5'd16 : cnt_s + nbit;
 026314           need_crc = crc_on_out || (arg[8:6] == 3'd7);
 021515           if (autopull && (osr_cnt >= pull_th) && tx_empty) begin
 021515             done = 1'b0;
%000000           end else if (need_crc && crc_busy) begin
%000000             done = 1'b0;
 002521           end else if (tx_on && (arg[8:6] == 3'd0) && ser_full) begin
 002521             done = 1'b0;                              // serializer full
 002278           end else begin
 002278             done = 1'b1;
 002207             if (autopull && (osr_cnt >= pull_th)) tx_pop_eng = 1'b1;
 002278             nx_osr     = osr_s;
 002278             nx_osr_cnt = cnt_sum;
 002144             if (need_crc) begin
 000134               crc_load      = 1'b1;
        `ifdef BUG_CRC_MSB_ORDER
                      crc_load_bits = val;                                       // planted bug: wrong bit order for MSB-first
        `else
 000134               crc_load_bits = wire_bits;
        `endif
 000134               crc_load_n    = nbit;
                    end
 002278             case (arg[8:6])
 001165               3'd0: begin
 000852                 if (tx_on) begin                      // bits go to the line coder, in wire order
 000313                   tx_app      = 1'b1;
 000313                   tx_app_bits = wire_bits;
 000313                   tx_app_n    = nbit;
                        end
                      end
 000642               3'd1: nx_x = val;
 000009               3'd2: nx_y = val;
 000065               3'd5: nx_pc = val[7:0];
%000000               3'd6: begin nx_isr = val; nx_isr_cnt = nbit; end
 000397               default: ;
                    endcase
                  end
                end
        
                // ------------------------------------------------------------
 045912         OP_PP: begin
 035402           if (!arg[8]) begin
                    // PUSH
%000000             if (arg[7] && (isr_cnt < push_th)) begin
%000000               done = 1'b1;
 010164             end else if (rx_full) begin
 010164               done = !arg[6];
~010164               if (done) begin
%000000                 nx_isr     = 16'd0;
%000000                 nx_isr_cnt = 5'd0;
                      end
 000346             end else begin
 000346               done         = 1'b1;
 000346               rx_push_eng  = 1'b1;
 000346               push_raw     = isr;
 000346               push_cnt     = isr_cnt;
 000346               nx_isr       = 16'd0;
 000346               nx_isr_cnt   = 5'd0;
                    end
 035402           end else begin
                    // PULL
%000000             if (arg[7] && (osr_cnt < pull_th)) begin
%000000               done = 1'b1;
 035069             end else if (tx_empty) begin
 035069               done = !arg[6];
 034773               if (done) begin
 000296                 nx_osr     = x;           // filler from X; the OSR stays marked empty, so a program
 000296                 nx_osr_cnt = 5'd16;       // can tell an underrun (jmp !osre, pull ifempty)
                      end
 000333             end else begin
 000333               done       = 1'b1;
 000333               tx_pop_eng = 1'b1;
 000333               nx_osr     = pull_word;
 000333               nx_osr_cnt = 5'd0;
                    end
                  end
                end
        
                // ------------------------------------------------------------
 000910         OP_MOV: begin
 000910           val      = mov_val;                         // copy, inverted, reversed, or %: counters and flags
 000910           mov_dst  = arg[8:6];
 000910           need_crc = (arg[2:0] == 3'd5) || (mov_dst == 3'd3);
 000016           if (need_crc && crc_busy) begin
 000016             done = 1'b0;
~000894           end else if (tx_on && (mov_dst == 3'd0) && ((ccnt != 5'd0) || stuff_due)) begin
%000000             done = 1'b0;                              // raw pin write waits for the coder to drain
 000894           end else begin
~000894             if (tx_on && (mov_dst == 3'd0)) tx_raw = 1'b1;
 000894             done = 1'b1;
 000894             case (mov_dst)
 000088               3'd1: nx_x = val;
 000042               3'd2: nx_y = val;
 000032               3'd3: nx_crc = {((arg[5:4] == 2'd1) ? 16'hFFFF : 16'h0000), val} & crc_mask;
%000000               3'd5: nx_pc = val[7:0];
 000254               3'd6: begin nx_isr = val; nx_isr_cnt = 5'd0; end
 000398               3'd7: begin nx_osr = val; nx_osr_cnt = 5'd0; end
 000080               default: ;                              // PINS and PINDIRS: the pin-write unit
                    endcase
                  end
                end
        
                // ------------------------------------------------------------
 000028         OP_IRQ: begin
 000028           case (arg[7:6])
 000028             2'd0: begin done = 1'b1; irq_set[arg[2:0]] = 1'b1; end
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
 001352         OP_SET: begin
 001352           done = !(tx_on && (arg[8:6] == 3'd0) && ((ccnt != 5'd0) || stuff_due));   // raw write waits for the coder
 001352           case (arg[8:6])
 000700             3'd0: if (done) tx_raw = tx_on;
 000174             3'd1: nx_x = {10'd0, arg[5:0]};
 000030             3'd2: nx_y = {10'd0, arg[5:0]};
 000050             3'd3: begin ev_arm_wr = 1'b1; ev_arm_val = arg[0]; end
%000000             3'd5: nx_xt = arg[1:0];
 000398             default: ;
                  endcase
                end
        
                // ------------------------------------------------------------
 000150         OP_LDI: begin
 000150           done = 1'b1;
 000100           if (arg[8]) nx_y = {8'd0, arg[7:0]};
 000100           else        nx_x = {8'd0, arg[7:0]};
                end
        
 000001         OP_MARK: begin
 000001           done = 1'b1;
 000001           mark = 1'b1;
                end
        
                // ------------------------------------------------------------
~000806         OP_MEM: if (!HAS_PBUF) done = 1'b1; else if (arg[8] && !arg[7]) begin
                  // the engine's own memory (own_acc below): a read reaches the OSR one clock later
 000312           done = 1'b1;
 000156           if (arg[6]) begin nx_isr = 16'd0; nx_isr_cnt = 5'd0; end
 000494         end else begin
 000494           case (arg[7:6])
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
 000032             2'd2: done = 1'b1;                                // MEM SEEK n
~000015             default: begin done = 1'b1; if (!arg[0]) nx_x = {8'd0, bptr}; end   // MEM TELL: X = pointer; or SEEK X
                  endcase
                end
        
                // ------------------------------------------------------------
%000000         OP_FAR: begin
%000000           done  = 1'b1;
%000000           if (arg[8]) nx_link = nx_pc;
%000000           nx_pc = arg[7:0];
                end
        
 000240         OP_ALU: begin
 000240           done = !(!arg[4] && (arg[2:0] == 3'd5) && crc_busy);
 000226           if ((arg[8:6] != 3'd5) && (arg[8:6] != 3'd7)) begin
~000014             if (arg[5]) nx_y = alu_r; else nx_x = alu_r;
                  end
 000240           case (arg[8:6])
%000000             3'd0:       nx_flag = alu_sum[16];
        `ifdef BUG_BORROW_INVERT
                    3'd1, 3'd5: nx_flag = alu_sum[16];                          // planted bug: carry, not borrow
        `else
 000014             3'd1, 3'd5: nx_flag = !alu_sum[16];
        `endif
%000000             3'd6:       nx_flag = alu_b[0];
 000226             3'd7:       nx_flag = |(alu_a & alu_b);
%000000             default: ;
                  endcase
                end
        
 000226         OP_JX: begin
 000226           done = 1'b1;
 000226           case (arg[8:6])
%000000             3'd1:    cond = flag;
 000226             3'd2:    cond = !flag;
%000000             3'd3:    cond = !jp;
%000000             3'd4:    cond = tx_empty;
%000000             3'd5:    cond = rx_full;
%000000             3'd6:    cond = (isr_cnt == 5'd0);
%000000             default: cond = 1'b0;
                  endcase
%000000           if (arg[8:6] == 3'd0) nx_pc = link;                           // RET
 000219           else if (cond)        nx_pc = {pc[7:6], arg[5:0]};
                end
        
 001723         default: done = 1'b1;   // reserved opcodes act as NOP
              endcase
        
              // one shared right-justification shifter for autopush and PUSH
 307722       if (rx_push_eng) rx_wdata_eng = (in_right && (push_cnt != 5'd0)) ? (push_raw >> (5'd16 - push_cnt)) : push_raw;
        
              // pin writes are decoded beside done, gated only by the stalls that apply to them
 308149       case (op)
 026314         OP_OUT: if ((arg[8:6] == 3'd4) || ((arg[8:6] == 3'd0) && !tx_on)) begin
 002459           pw_en  = !(autopull && (osr_cnt >= pull_th) && tx_empty) && !(crc_on_out && crc_busy);
 002459           pw_dir = (arg[8:6] == 3'd4); pw_val = out_val; pw_base = out_base; pw_n = nbit;
                end
 000910         OP_MOV: if ((arg[8:6] == 3'd0) || (arg[8:6] == 3'd4)) begin
 000080           pw_en  = !((arg[2:0] == 3'd5) && crc_busy) && !((arg[8:6] == 3'd0) && tx_on && ((ccnt != 5'd0) || stuff_due));
 000080           pw_dir = (arg[8:6] == 3'd4); pw_val = mov_val; pw_base = out_base; pw_n = out_count;
                end
 001352         OP_SET: if ((arg[8:6] == 3'd0) || (arg[8:6] == 3'd4)) begin
 001098           pw_en  = !((arg[8:6] == 3'd0) && tx_on && ((ccnt != 5'd0) || stuff_due));
 001098           pw_dir = (arg[8:6] == 3'd4); pw_val = {10'd0, arg[5:0]}; pw_base = set_base; pw_n = {2'd0, set_count};
                end
 279573         default: ;
              endcase
        
              // the single shared pin-write unit (instruction writes win over side-set)
 306324       if (pw_en) begin
 001127         if (pw_dir) nx_pdir = put_bits(nx_pdir, pw_val, pw_base, pw_n);
 001127         else        nx_pout = put_bits(nx_pout, pw_val, pw_base, pw_n);
              end
            end
          end
        
          wire _unused_shr = &{shr32[31:16], 1'b0};    // only the low half of the right shift is used
        
          // Address for the synchronous program memory: the PC this engine will have after the
          // coming clock edge, so the memory output always holds the instruction at PC.
          // MEM READ / WRITE OWN completes in this clock and takes the memory port for it; the next clock
          // fetches again. Never together with restart or an event (exec is 0 then).
          assign own_acc  = HAS_PBUF && exec && (op == OP_MEM) && arg[8] && !arg[7];
          assign own_we   = own_acc && arg[6];
 9177092   assign fetch_pc = own_acc ? bptr : restart ? start_pc : (ev_fire ? ev_pc : ((exec && done) ? nx_pc : pc));
          // The PC changes only on reset, restart, an event or a tick, so the memory only needs a read
          // then; in other cycles its output still holds the instruction at PC. These signals are early
          // in the cycle (no instruction decode), so the read enable adds no delay to the critical paths.
          assign fetch_en = !rst_n || restart || ev_fire || tick || mbusy;
        
          // ------------------------------------------------------------------
          // next-state helpers for the divider and the line coder
          // ------------------------------------------------------------------
 035914   wire        do_ins = exec && done;                       // an instruction completes this clock
        
          // packet buffer outputs (the pointer registers are a gated group below)
 000806   wire        mem_ins = HAS_PBUF && do_ins && (op == OP_MEM);
          assign buf_addr  = bptr;
          assign buf_we    = mem_ins && !arg[8] && (arg[7:6] == 2'd1);
          assign buf_wdata = isr;
          assign buf_rd    = bmoved;
        
~9177349   wire [16:0] div_n = restart ? {1'b0, clkdiv} :
 6709239                       (!enable ? div_cnt :
 2461864                       (rx_resync ? rx_reload :             // clock recovery
 2461857                       ((ev_fire && !ev_keep) ? tgt :
~2136813                       (tick ? 17'd0 : (((xt != 2'd0) && div_end) ? div_cnt : div_cnt + 17'd1)))));
        
          // serializer
 000313   wire        tx_append = do_ins && tx_app;
 9177091   wire [15:0] cbuf_n    = tx_append ? (b_base | (tx_app_bits << c_base)) : b_base;
 9177091   wire [4:0]  ccnt_n    = tx_append ? (c_base + tx_app_n) : c_base;
 9177331   wire        mact_n    = (do_ins && tx_raw) ? 1'b0 : (tx_emit ? 1'b1 : ((tick && tx_on) ? 1'b0 : mact));
 9173418   wire        cur_n     = tx_emit ? tx_bit : cur;
          // A raw write sets the line to the written pin level. Taking it from pins_out_r one clock
          // later (line_e) keeps the pin-write unit out of the line-coder flops (slow-corner setup path).
 9177331   wire        line_e    = line_pend ? pins_out_r[ob_q] : line;
 9177331   wire        lvl_e     = line_pend ? pins_out_r[ob_q] : coder_lvl;   // coder level as the model sees it (bench only)
 9177331   wire        line_n    = (do_ins && tx_raw) ? line_e :
        `ifdef BUG_NRZI_INVERT
                                  (tx_emit ? ((tx_mode_e == 2'd2) ? (tx_bit ? ~line_e : line_e) : tx_bit) : line_e);   // planted bug: toggles on 1
        `else
 9173345                           (tx_emit ? ((tx_mode_e == 2'd2) ? (tx_bit ? line_e : ~line_e) : tx_bit) : line_e);
        `endif
~002434   wire [16:0] tgt_n     = {1'b0, clkdiv} + {16'd0, stretch_n};
~000514   wire [16:0] half_at   = (tgt_n + 17'd1) >> 1;
 137135   wire        half_n    = (div_n >= half_at);
        `ifdef BUG_MANCH_PHASE
          wire        lvl_n     = ((tx_mode_e == 2'd3) && mact_n) ? (half_n ? ~cur_n : cur_n) : line_n;   // planted bug: halves swapped
        `else
 9167116   wire        lvl_n     = ((tx_mode_e == 2'd3) && mact_n) ? (half_n ? cur_n : ~cur_n) : line_n;
        `endif
 456946   wire [2:0]  trun_inc  = (trun == 3'd7) ? 3'd7 : trun + 3'd1;
        
          // deserializer
 000952   wire        rx_takes  = do_ins && rx_take;
 9176452   wire [15:0] r_base    = rx_takes ? (rbuf >> rx_take_n) : rbuf;
 9176452   wire [4:0]  rc_base   = rx_takes ? (rcnt - rx_take_n) : rcnt;
        `ifdef BUG_DESTUFF_KEEP
          wire        r_app     = rx_sample && (rc_base < 5'd16);                    // planted bug: stuff bit kept
        `else
 008286   wire        r_app     = rx_sample && !r_stuff && (rc_base < 5'd16);
        `endif
 172734   wire [2:0]  rrun_inc  = (rrun == 3'd7) ? 3'd7 : rrun + 3'd1;
        
          // effective pin outputs: the coder owns OUT_BASE (and OUT_BASE+1 for a differential pair)
~000144   wire [15:0] cm0 = 16'd1 << out_base;
~001452   wire [15:0] cm1 = tx_diff_e ? (16'd1 << (out_base + 4'd1)) : 16'd0;
          // the coder owns its pins from its first bit until a raw pin write (so SET can make USB SE0 or J)
~691223   wire [15:0] pins_out_c = (tx_on && coder_own) ? ((pins_out_r & ~(cm0 | cm1)) | (coder_lvl ? cm0 : cm1)) : pins_out_r;
        
          // Output phase (OUT_PHASE). The pins take the new values only when the divider is half a tick past the
          // instruction. With RX_SYNC the ticks sit mid-bit, so this is the bit boundary of the received clock: a
          // receiver can answer in a bit slot (CAN ACK) from the slot's start. Off (the default), the registers are
          // not clocked and the pins follow the engine directly, as before.
        `ifdef BUG_OUT_PHASE_EVERY_CLOCK
          wire        ph_half  = 1'b1;                                         // planted bug: no half-tick wait
        `else
 137103   wire        ph_half  = (div_cnt == {2'b0, clkdiv[15:1]});
        `endif
 000577   wire        en_pin   = !rst_n || (out_phase && (!enable || restart || ph_half));
 711528   assign pins_out = out_phase ? po_q : pins_out_c;
 331156   assign pins_dir = out_phase ? pd_q : pins_dir_r;
        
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
 137152   wire en_ins = !rst_n || restart || ev_fire || tick || mread;                 // instruction registers
 000250   wire en_tmr = !rst_n || restart || enable;                          // timer, divider
 136786   wire en_crc = !rst_n || restart || tick || crc_load || crc_busy;    // CRC unit
 000200   wire en_txc = !rst_n || restart || ev_fire || tx_on || line_pend || (coder_lvl != line);   // TX coder
 000205   wire en_rxc = !rst_n || restart || ev_fire || rx_code;              // RX decoder
 001005   wire en_buf = !rst_n || (HAS_PBUF && (restart || bmoved || bmoved2 || (exec && (op == OP_MEM)))); // packet buffer pointer
 2468858   wire gclk_ins, gclk_tmr, gclk_crc, gclk_txc, gclk_rxc, gclk_buf, gclk_pin;
          pemu_cg u_cg_ins (.clk(clk), .en(en_ins), .gclk(gclk_ins));
          pemu_cg u_cg_tmr (.clk(clk), .en(en_tmr), .gclk(gclk_tmr));
          pemu_cg u_cg_crc (.clk(clk), .en(en_crc), .gclk(gclk_crc));
          pemu_cg u_cg_txc (.clk(clk), .en(en_txc), .gclk(gclk_txc));
          pemu_cg u_cg_rxc (.clk(clk), .en(en_rxc), .gclk(gclk_rxc));
          pemu_cg u_cg_buf (.clk(clk), .en(en_buf), .gclk(gclk_buf));
          pemu_cg u_cg_pin (.clk(clk), .en(en_pin), .gclk(gclk_pin));
        
          // always clocked: single-bit flags
 9177260   always @(posedge clk) begin
 9176485     if (!rst_n || restart) begin
 000775       jp_q   <= rst_n && jp;
 000775       tmo_q  <= 1'b0;
 000775       viol_q <= 1'b0;
 000775       mbusy  <= 1'b0;
 000775       mread  <= 1'b0;
 9176485     end else begin
 9176485       jp_q   <= jp;
 9176485       tmo_q  <= !mark && (y != 16'd0) && (timer >= y);        // MARK also drops a time-out that was due
 9176485       viol_q <= rx_sample && r_stuff && (rx_d == rlast) && !ev_fire;
 9176485       mbusy  <= own_acc;
 9176485       mread  <= own_acc && !arg[6];
            end
          end
        
 9177260   always @(posedge clk) begin
 000720     if (!rst_n) begin
 000720       ev_last   <= 1'b0;
 000720       ev_arm    <= 1'b0;
 000720       line_pend <= 1'b0;
 000720       rx_lvl    <= 1'b0;
 000055     end else if (restart) begin
 000055       ev_last   <= pins_in[ev_pin];
 000055       ev_arm    <= 1'b1;
 000055       line_pend <= 1'b0;
 000055       rx_lvl    <= rx_s;
 9176436     end else if (ev_fire) begin
 000049       ev_last   <= pins_in[ev_pin];
        `ifndef BUG_EVENT_NO_ONESHOT
 000049       ev_arm    <= 1'b0;          // one-shot: the vector code re-arms with SET EVENT, 1
        `endif
 000049       line_pend <= 1'b0;
 000049       rx_lvl    <= rx_s;
 9176436     end else begin
 9176436       ev_last   <= pins_in[ev_pin];
 9176436       rx_lvl    <= rx_s;
 9176436       line_pend <= do_ins && tx_raw;
 9176363       if (do_ins && tx_raw) ob_q <= out_base;
 9176386       if (do_ins && ev_arm_wr) ev_arm <= ev_arm_val;
            end
          end
        
          // instruction registers: change only on reset, restart, an event or a tick
~330810   always @(posedge gclk_ins) if (`PEMU_CG_ON(en_ins)) begin
 000720     if (!rst_n) begin
 000720       pc          <= 8'd0;
 000720       link        <= 8'd0;
 000720       flag        <= 1'b0;
 000720       xt          <= 2'd0;
 000720       x           <= 16'd0;
 000720       y           <= 16'd0;
 000720       osr         <= 16'd0;
 000720       osr_cnt     <= 5'd16;
 000720       isr         <= 16'd0;
 000720       isr_cnt     <= 5'd0;
 000720       dly         <= 3'd0;
 000720       last_pins   <= 16'd0;
 000720       irq_waiting <= 1'b0;
 000720       stall_q     <= 1'b0;
 000720       pins_out_r  <= 16'd0;
 000720       pins_dir_r  <= 16'd0;
 000055     end else if (restart) begin
 000055       pc          <= start_pc;
 000055       link        <= 8'd0;
 000055       flag        <= 1'b0;
 000055       xt          <= 2'd0;
 000055       x           <= 16'd0;
 000055       y           <= 16'd0;
 000055       osr         <= 16'd0;
 000055       osr_cnt     <= 5'd16;
 000055       isr         <= 16'd0;
 000055       isr_cnt     <= 5'd0;
 000055       dly         <= 3'd0;
 000055       last_pins   <= pins_in;
 000055       irq_waiting <= 1'b0;
 000055       stall_q     <= 1'b0;
~000055       pins_dir_r  <= rel_start ? 16'd0 : own;
 000049     end else if (ev_fire) begin
              // pin-event vector: resynchronise to the vector, like a restart that keeps the data
 000049       pc          <= ev_pc;
~000049       if (!ev_keep) xt <= 2'd0;
 000049       isr         <= 16'd0;
 000049       isr_cnt     <= 5'd0;
 000049       dly         <= 3'd0;
 000049       irq_waiting <= 1'b0;
 000049       stall_q     <= 1'b0;
 000049       last_pins   <= pins_in;
 329830     end else if (tick) begin
 329830       last_pins <= pins_in;
 021687       if (dly != 3'd0) begin
 021687         dly <= dly - 3'd1;
        `ifdef BUG_OWN_MEM_NO_WAIT
              end else begin
        `else
~308143       end else if (!mbusy) begin
        `endif
        `ifdef BUG_SIDE_ONLY_ON_DONE
                if (done) pins_out_r <= nx_pout;                               // planted bug: side-set lost while stalled
        `else
 308143         pins_out_r  <= nx_pout;
        `endif
 308143         irq_waiting <= nx_irq_waiting;
 308143         stall_q     <= !done;
 308143         pins_dir_r  <= nx_pdir;                // equals side_pdir while stalled: direction writes only come with done
 262969         if (done) begin
 045174           pc       <= nx_pc;
 045174           link     <= nx_link;
 045174           flag     <= nx_flag;
 045174           xt       <= nx_xt;
 045174           x        <= nx_x;
 045174           y        <= nx_y;
 045174           osr      <= nx_osr;
 045174           osr_cnt  <= nx_osr_cnt;
 045174           isr      <= nx_isr;
 045174           isr_cnt  <= nx_isr_cnt;
        `ifdef BUG_DELAY_EXTRA
                  dly      <= (dly_field != 3'd0) ? dly_field + 3'd1 : 3'd0;  // planted bug: one tick too long
        `else
 045174           dly      <= dly_field;
        `endif
                end
              end
            end
            // MEM READ OWN: the word arrives one clock after the instruction (nothing else writes the OSR then)
 330654     if (rst_n && !restart && mread) begin
 000156       osr     <= instr;
 000156       osr_cnt <= 5'd0;
            end
          end
        
          // timer (counts clocks while enabled) and tick divider
~2468858   always @(posedge gclk_tmr) if (`PEMU_CG_ON(en_tmr)) begin
 000720     if (!rst_n) begin
 000720       timer   <= 16'd0;
 000720       div_cnt <= 17'd0;
 000720       fracc   <= 4'd0;
 000720       stretch <= 1'b0;
 000055     end else if (restart) begin
 000055       timer   <= 16'd0;
 000055       div_cnt <= div_n;         // = CLKDIV: first instruction runs on the next clock
 000055       fracc   <= 4'd0;
 000055       stretch <= 1'b0;
 2468034     end else if (ev_fire && !ev_keep) begin
~000049       if ((timer != 16'hFFFF) && (tick || !tmr_tick)) timer <= timer + 16'd1;
 000049       div_cnt <= div_n;         // CLKDIV (next clock), or mid-bit with clock recovery
 2468034     end else begin
 2468034       div_cnt <= div_n;
 2468034       stretch <= stretch_n;
 2138204       if (tick) fracc <= frac_sum[3:0];
~2468034       if (enable) begin
 000001         if (mark)                   timer <= 16'd1;     // timer = clocks elapsed since MARK
 1245978         else if ((timer != 16'hFFFF) && (tick || !tmr_tick)) timer <= timer + 16'd1;
              end
            end
          end
        
          // CRC unit
~334189   always @(posedge gclk_crc) if (`PEMU_CG_ON(en_crc)) begin
 000720     if (!rst_n) begin
 000720       crc     <= 32'd0;
 000720       crc_buf <= 16'd0;
 000720       crc_n   <= 5'd0;
 000055     end else if (restart) begin
 000055       crc_buf <= 16'd0;
 000055       crc_n   <= 5'd0;
 333404     end else if (ev_fire) begin
~000010       if (crc_busy) begin
%000000         crc     <= crc_step;
%000000         crc_buf <= crc_buf >> 1;
%000000         crc_n   <= crc_n - 5'd1;
              end
 333404     end else begin
 000449       if (crc_load) begin
 000449         crc_buf <= crc_load_bits;
 000449         crc_n   <= crc_load_n;
 329051       end else if (crc_busy) begin
 003904         crc     <= crc_step;
 003904         crc_buf <= crc_buf >> 1;
 003904         crc_n   <= crc_n - 5'd1;
              end
 288984       if (tick && (dly == 3'd0) && done && !crc_load && !crc_busy) crc <= nx_crc;
            end
          end
        
          // TX line coder (serializer)
~459188   always @(posedge gclk_txc) if (`PEMU_CG_ON(en_txc)) begin
 000720     if (!rst_n) begin
 000720       coder_own <= 1'b0;
 000720       cbuf      <= 16'd0;
 000720       ccnt      <= 5'd0;
 000720       cur       <= 1'b0;
 000720       mact      <= 1'b0;
 000720       line      <= 1'b0;
 000720       trun      <= 3'd0;
 000720       tlast     <= 1'b0;
 000720       coder_lvl <= 1'b0;
 000055     end else if (restart) begin
 000055       coder_own <= 1'b0;
 000055       cbuf      <= 16'd0;
 000055       ccnt      <= 5'd0;
 000055       mact      <= 1'b0;
 000055       cur       <= 1'b0;
 000055       line      <= pins_out_r[out_base];
 000055       coder_lvl <= pins_out_r[out_base];
 000055       trun      <= 3'd0;
 000055       tlast     <= 1'b0;
 458364     end else if (ev_fire) begin
 000049       cbuf      <= 16'd0;         // both line coders restart
 000049       ccnt      <= 5'd0;
 000049       mact      <= 1'b0;
 000049       coder_own <= 1'b0;
 000049       line      <= line_e;
 000049       coder_lvl <= line_e;
 000049       trun      <= 3'd0;
 000049       tlast     <= 1'b0;
 458364     end else begin
 000073       if (do_ins && tx_raw) coder_own <= 1'b0;
 454305       else if (tx_emit)     coder_own <= 1'b1;
 458364       cbuf      <= cbuf_n;
 458364       ccnt      <= ccnt_n;
 458364       mact      <= mact_n;
 458364       cur       <= cur_n;
 458364       line      <= line_n;
 458364       coder_lvl <= lvl_n;
 000073       if (do_ins && tx_raw) begin
 000073         trun  <= 3'd0;
 000073         tlast <= 1'b0;
 454305       end else if (tx_emit) begin
 003986         trun  <= ((tx_bit == tlast) && (trun != 3'd0)) ? trun_inc : 3'd1;
 003986         tlast <= tx_bit;
              end
            end
          end
        
          // RX line coder (deserializer)
~255279   always @(posedge gclk_rxc) if (`PEMU_CG_ON(en_rxc)) begin
 000720     if (!rst_n) begin
 000720       rbuf  <= 16'd0;
 000720       rcnt  <= 5'd0;
 000720       rprev <= 1'b0;
 000720       rrun  <= 3'd0;
 000720       rlast <= 1'b0;
 000055     end else if (restart) begin
 000055       rbuf  <= 16'd0;
 000055       rcnt  <= 5'd0;
 000055       rprev <= rx_s;
 000055       rrun  <= 3'd0;
 000055       rlast <= 1'b0;
 254455     end else if (ev_fire) begin
 000049       rbuf  <= (manch_rx && rx_sample) ? {15'd0, rx_s} : 16'd0;   // Manchester: the edge is the first bit
 000049       rcnt  <= (manch_rx && rx_sample) ? 5'd1 : 5'd0;
 000049       rprev <= rx_lvl;        // level before the edge, for NRZI decoding of the first bit
 000049       rrun  <= 3'd0;
 000049       rlast <= 1'b0;
 254455     end else begin
 254455       rbuf <= r_app ? (r_base | ({15'd0, rx_d} << rc_base)) : r_base;
              // end of a Manchester frame: a word in progress (bits waiting, or bits already in the ISR) is
              // completed with zeros (the bits above rcnt are 0)
 254455       rcnt <= r_app ? (rc_base + 5'd1) : ((rx_lost && ((rc_base != 5'd0) || (isr_cnt != 5'd0))) ? 5'd16 : rc_base);
 025679       if (rx_sample) begin
 025679         rprev <= rx_s;
 025679         rlast <= rx_d;
 025679         rrun  <= manch_rx ? 3'd0 : (((rx_d == rlast) && (rrun != 3'd0)) ? rrun_inc : 3'd1);
 218087       end else if (manch_rx && rx_code && tick) begin
 010689         rrun  <= rrun_inc;    // Manchester receive: a bit time without a mid-bit edge
              end
            end
          end
        
          // packet buffer pointer: clocked only around MEM instructions
          // output phase registers: clocked only with OUT_PHASE (see above)
~002867   always @(posedge gclk_pin) if (`PEMU_CG_ON(en_pin)) begin
 002147     if (!rst_n) begin
 000720       po_q <= 16'd0;
 000720       pd_q <= 16'd0;
 002147     end else begin
 002147       po_q <= pins_out_c;
 002147       pd_q <= pins_dir_r;
            end
          end
        
~003561   always @(posedge gclk_buf) if (`PEMU_CG_ON(en_buf)) begin
 002786     if (!rst_n || restart) begin
 000775       bptr    <= 8'd0;
 000775       bmoved  <= 1'b1;
 000775       bmoved2 <= 1'b1;
 000775       buf_act <= 1'b0;
 002786     end else begin
 002786       bmoved2 <= bmoved;
 000032       if (mem_ins && (arg[7:6] == 2'd2)) bptr <= {arg[8], arg[8], arg[5:0]};
%000000       else if (mem_ins && arg[7] && arg[0]) bptr <= x[7:0];        // SEEK X
 001995       else if (mem_ins && !arg[7])       bptr <= bptr + 8'd1;     // read and write step the pointer
 002786       bmoved <= mem_ins && ((arg[7:6] != 2'd3) || arg[0]);
 002313       if (HAS_PBUF && exec && (op == OP_MEM) && !arg[8]) buf_act <= 1'b1;                // asked for on the first try
            end
          end
        `undef PEMU_CG_ON
        
        endmodule
        
