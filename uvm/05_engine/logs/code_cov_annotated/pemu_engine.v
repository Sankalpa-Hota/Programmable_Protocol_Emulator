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
 000020   reg  [3:0] ob_q;                 // OUT_BASE of that raw write (OUT_BASE may change in the next clock)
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
 209923   function [15:0] rev16;
            input [15:0] v;
 209923     integer k;
 209923     begin
 3358768       for (k = 0; k < 16; k = k + 1) rev16[k] = v[15-k];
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
~098318   // stall compares against n = arg + 1, with the arithmetic moved onto the registers so the
          // instruction field only meets one comparator
 002994   wire [5:0]  push_k    = {1'b0, push_th} - {1'b0, isr_cnt} - 6'd1;       // IN reaches push_th when arg >= push_k
 002271   wire        push_now  = push_k[5] || ({2'd0, arg[3:0]} >= push_k);
 036061   wire        ser_full  = c_base[4] || ({1'b0, arg[3:0]} >= (5'd16 - c_base));   // c_base + n > 16
 164266   wire [15:0] b_base    = tx_pop ? (cbuf >> 1) : cbuf;
 000522 
 007791   wire        rx_s      = pins_in[in_base];
 000020   wire        manch_rx  = (tx_mode_e == 2'd3);
 076350   wire        rx_d      = manch_rx ? rx_s :                                // Manchester: the level after the mid-bit edge
 020857                           (((tx_mode_e == 2'd2) || rx_nrzi_e) ? (rx_s == rprev) : rx_s);   // NRZI: no change = 1
 000648   wire        r_stuff   = !manch_rx && (stuff_n_e != 3'd0) && (rrun == stuff_n_e) && (stuff_any || rlast);
          // Clock recovery. NRZ / NRZI: every edge of IN_BASE re-phases the divider to mid-bit, and the
          // bit is sampled at the next tick.
          // Manchester (TX_MODE = 3): only mid-bit edges count, and each one delivers its bit at once (the
          // new level is the bit value), so no sample point has to be placed inside a 2-clock half bit.
          // The divider restarts at every accepted edge; an edge is accepted once 3/4 of a bit has passed
~000022   // (a boundary edge comes after 1/2), or after a whole bit without one, or when it starts a packet.
          // rrun (the de-stuffing run counter, unused in Manchester) counts bit times without an edge:
          // at 2 the frame has ended, and the deserializer fills its last word with zeros (see below).
          // divider value at about 3/4 bit: CLKDIV - CLKDIV/4, a shift and one subtractor (the exact
 000872   // CLKDIV - (CLKDIV+1)/4 needs an incrementer as well and decodes the same from 5 clocks per bit up)
~000031   wire [16:0] rx_win    = {1'b0, clkdiv} - {3'd0, clkdiv[15:2]};
 002298 `ifdef BUG_MANCH_RX_NO_WINDOW
~000168   wire        rx_mid    = 1'b1;                                            // planted bug: boundary edges count too
 074345 `else
 074345   wire        rx_mid    = !manch_rx || ev_fire || (rrun != 3'd0) || (div_cnt >= rx_win);
 000164 `endif
 009433   wire        rx_resync = rx_sync && (rx_s != rx_lvl) && rx_mid;
~000224   wire [16:0] rx_reload = manch_rx ? 17'd0 : {2'b0, clkdiv[15:1]};       // Manchester: restart at the edge
 094178   wire        rx_sample = manch_rx ? (rx_resync && rx_code && !restart)
 070871                                    : (tick && rx_code && !restart && !ev_fire);
 003141   wire        rx_lost   = manch_rx && rx_code && (rrun >= 3'd2);           // two bit times without a mid-bit edge
        
          // side-set and delay split of the DS field
 001615   wire [2:0] side_val  = ds >> (3 - side_count);
 000086   wire [2:0] dly_mask  = 3'b111 >> side_count;
 001816   wire [2:0] dly_field = ds & dly_mask;
        
          // ------------------------------------------------------------------
          // CRC step (1 bit per clock, reflected form)
~000030   // ------------------------------------------------------------------
          // CRC width follows the polynomial: in reflected form the top set bit of POLY is
          // bit (width - 1), so smearing it to the right gives the mask of used CRC bits.
          // crc_mask[i] = OR of poly_e[31:i], built as a chain (31 two-input ORs; POLY is configuration,
          // so the chain's depth does not matter).
~000019   wire [31:0] crc_mask;
          assign crc_mask[31] = poly_e[31];
          genvar gm;
 001500   generate
            for (gm = 0; gm < 31; gm = gm + 1) begin : g_crc_mask
              assign crc_mask[gm] = crc_mask[gm + 1] | poly_e[gm];
            end
          endgenerate
 006620   wire [31:0] crc_step = ((crc >> 1) ^ (((crc[0] ^ crc_buf[0]) != 1'b0) ? poly_e : 32'd0)) & crc_mask;
 004392 
 000342   // ------------------------------------------------------------------
 000259   // execute (combinational)
 000273   // ------------------------------------------------------------------
 008152   reg        done;
 006233   reg [5:0]  nx_pc;
 000895   reg [15:0] nx_x, nx_y, nx_osr, nx_isr;
 000818   reg [4:0]  nx_osr_cnt, nx_isr_cnt;
 000209   reg [15:0] nx_pout, nx_pdir, side_pdir;
 000879   reg [31:0] nx_crc;
 000456   reg        crc_load;
 000138   reg [15:0] crc_load_bits;
 005165   reg [4:0]  crc_load_n;
 001052   reg        mark;
 000225   reg        nx_irq_waiting;
 000357 
 000856   // scratch values
 010034   reg [15:0] src_v;
 005568   reg [15:0] val;
 001244   reg [15:0] osr_s;
 000776   reg [4:0]  cnt_s;
 005054   reg [4:0]  cnt_sum;
 003405   reg [15:0] isr_s;
 004061   reg        need_crc;
 002382   reg        cond;
 000536   reg [3:0]  wpin;
 004967   reg [2:0]  mov_dst;
~001067   // one shared pin-write unit for OUT / MOV / SET to pins or pin directions
~002905   reg [15:0] side_res;
 001107   // shared shift datapath (OUT and IN never execute in the same tick)
 000189   reg [15:0] osr_in;               // OSR after an autopull refill (OUT)
 004408   reg [15:0] in_val;               // IN source bits, masked to n
~001096   reg [31:0] shl32;                // {16'b0, OSR or ISR} << n
~002905   reg [31:0] shr32;                // {0, OSR} or {IN bits, ISR} >> n
~000752   reg [15:0] wire_bits;            // OUT bits in the order they leave (CRC feed, serializer)
 000455   reg [15:0] push_raw;             // word to push, before right-justification
 000666   reg [4:0]  push_cnt;
 000057   // line coder requests from the instruction being executed
~000060   reg        tx_app;               // OUT PINS appends bits to the serializer
 000283   reg [15:0] tx_app_bits;
 000059   reg [4:0]  tx_app_n;
 000540   reg        tx_raw;               // SET / MOV PINS wrote the coder pin directly
 001155   reg        rx_take;              // IN PINS takes bits from the deserializer
 001122   reg [4:0]  rx_take_n;
 000345   reg        ev_arm_wr;            // SET EVENT
 000244   reg        ev_arm_val;
 000951   reg        pw_en;
 117454   reg        pw_dir;
 117454   reg [15:0] pw_val;
 000891   reg [15:0] out_val;              // OUT value, for the pin-write unit
 010039   reg [15:0] mov_val;              // MOV value, for the pin-write unit
 000890   reg [3:0]  pw_base;
 117454   reg [4:0]  pw_n;
        
 182752   always @* begin
 182752     done           = 1'b0;
 117454 `ifdef BUG_WRAP_IGNORED
 117454     nx_pc          = pc + 6'd1;                                          // planted bug: no wrap
 117454 `else
 182752     nx_pc          = (pc == wrap_top) ? wrap_bot : pc + 6'd1;
 117454 `endif
 182752     nx_x           = x;
 182752     nx_y           = y;
 182752     nx_osr         = osr;
 182752     nx_osr_cnt     = osr_cnt;
 182752     nx_isr         = isr;
 182752     nx_isr_cnt     = isr_cnt;
 182752     nx_pout        = pins_out_r;
 182752     nx_pdir        = pins_dir;
 182752     side_pdir      = pins_dir;
 182752     nx_crc         = crc;
 182752     crc_load       = 1'b0;
 182752     crc_load_bits  = 16'd0;
 182752     crc_load_n     = 5'd0;
 182752     mark           = 1'b0;
 182752     nx_irq_waiting = irq_waiting;
 182752     side_res       = 16'd0;
 182752     tx_app         = 1'b0;
 182752     tx_app_bits    = 16'd0;
 182752     tx_app_n       = 5'd0;
 182752     tx_raw         = 1'b0;
 182752     rx_take        = 1'b0;
 182752     rx_take_n      = 5'd0;
 182752     ev_arm_wr      = 1'b0;
 182752     ev_arm_val     = 1'b0;
 182752     pw_en          = 1'b0;
 182752     pw_dir         = 1'b0;
 182752     pw_val         = 16'd0;
 182752     pw_base        = 4'd0;
 182752     pw_n           = 5'd0;
 182752     irq_set        = 8'd0;
 182752     irq_clr        = 8'd0;
 182752     tx_pop_eng     = 1'b0;
 182752     rx_push_eng    = 1'b0;
 182752     rx_wdata_eng   = 16'd0;
 182752     src_v          = 16'd0;
 182752     val            = 16'd0;
 182752     osr_s          = osr;
 182752     cnt_s          = osr_cnt;
 182752     cnt_sum        = 5'd0;
 182752     isr_s          = isr;
 182752     need_crc       = 1'b0;
 182752     cond           = 1'b0;
 182752     wpin           = 4'd0;
 182752     mov_dst        = 3'd0;
 011934 
 013528     // common source selector for IN and MOV
 182752     case ((op == OP_MOV) ? arg[2:0] : arg[8:6])
 119201       3'd0: src_v = pins_rot;
 016706       3'd1: src_v = x;
 015081       3'd2: src_v = y;
 010955       3'd3: src_v = 16'd0;
 117454       3'd4: src_v = timer;
 117454       3'd5: src_v = crc[15:0];
 006879       3'd6: src_v = isr;
 008752       3'd7: src_v = osr;
 117454     endcase
 117454 
 117454     // ---- shared datapath, computed once for the current instruction ----
 182752     osr_in    = (autopull && (osr_cnt >= pull_th)) ? pull_word : osr;
 182752     in_val    = ((rx_code && (arg[8:6] == 3'd0)) ? rbuf : src_v) & nmask;
            // shift by nbit = arg + 1 as a fixed 1-bit shift then a shift by arg: the shifter's
 077951     // select lines come straight from the instruction field, not through an adder
 182752     shl32     = {15'd0, (op == OP_OUT) ? osr_in : isr, 1'b0} << arg[3:0];
 182752     shr32     = {1'b0, ((op == OP_OUT) ? {16'd0, osr_in} : {in_val, isr}) >> 1} >> arg[3:0];
 182752     wire_bits = out_right ? (osr_in & nmask) : (rev16(osr_in) & nmask);
 182752     out_val   = out_right ? (osr_in & nmask) : shl32[31:16];
 182752     case (arg[5:4])
 011187       2'd1:    mov_val = ~src_v;
 039503       2'd3:    mov_val = (arg[2:0] == 3'd6) ? {11'd0, isr_cnt} : (arg[2:0] == 3'd7) ? {11'd0, osr_cnt} : src_v;
 013197       2'd2:    mov_val = rev16(src_v);
 145853       default: mov_val = src_v;
 004796     endcase
 182752     push_raw  = 16'd0;
 182752     push_cnt  = 5'd0;
 000573 
 110245     if (exec) begin
              // side-set is applied every time the instruction is tried
 072507       side_res = put_bits(side_dir ? pins_dir : pins_out_r, {13'd0, side_val}, side_base, {3'd0, side_count});
 061250       if (side_dir) side_pdir = side_res;
 061250       else          nx_pout   = side_res;
 072507       nx_pdir = side_pdir;
 000479 
 072507       case (op)
 000190         // ------------------------------------------------------------
 006991         OP_JMP: begin
 006991           done = 1'b1;
 006991           case (arg[8:6])
 004213             3'd0: cond = 1'b1;
 000130             3'd1: cond = (x == 16'd0);
        `ifdef BUG_XDEC_BEFORE_TEST
 003768             3'd2: begin cond = (x != 16'd1); nx_x = x - 16'd1; end   // planted bug: tests the decremented value
        `else
 000289             3'd2: begin cond = (x != 16'd0); nx_x = x - 16'd1; end
        `endif
 011771             3'd3: cond = (y == 16'd0);
 011771             3'd4: begin cond = (y != 16'd0); nx_y = y - 16'd1; end
 001019             3'd5: cond = (x != y);
 001019             3'd6: cond = pins_in[jmp_pin];
 001019 `ifdef BUG_OSRE_COND
                    3'd7: cond = (osr_cnt <= pull_th);                          // planted bug: off by one
 001875 `else
 001875             3'd7: cond = (osr_cnt < pull_th);
 001875 `endif
                  endcase
 006422           if (cond) nx_pc = arg[5:0];
 004195         end
        
 004102         // ------------------------------------------------------------
 009272         OP_WAIT: begin
 009272           case (arg[7:6])
 004682             2'd0: begin
 004682               wpin = arg[3:0];
 001921               done = (pins_in[wpin] == arg[8]);
                    end
 002003             2'd1: begin
 004682               wpin = in_base + arg[3:0];
 002003               done = (pins_in[wpin] == arg[8]);
                    end
 003127             2'd2: begin
 003127               done = (irq_in[arg[2:0]] == arg[8]);
        `ifndef BUG_IRQ_WAIT_NO_CLEAR
 003048               if (done && arg[8]) irq_clr[arg[2:0]] = 1'b1;
 003695 `endif
 003695             end
 002232             2'd3: begin
 002221               wpin = in_base + arg[3:0];
 003695 `ifdef BUG_EDGE_AS_LEVEL
 003695               done = (pins_in[wpin] == arg[8]);                         // planted bug: level, not edge
 001660 `else
 002221               done = (last_pins[wpin] != arg[8]) && (pins_in[wpin] == arg[8]);
 000037 `endif
 000037             end
                  endcase
 001715         end
 000283 
                // ------------------------------------------------------------
 030020         OP_IN: begin
 030020           val = in_val;                                         // pins / X / Y / ... or decoded line bits
 028719           if (in_right) isr_s = shr32[15:0];                    // (isr >> n) | (val << (16 - n))
 001301           else          isr_s = shl32[15:0] | val;              // (isr << n) | val
 030020           cnt_sum = (({1'b0, isr_cnt} + {1'b0, nbit}) > 6'd16) ? 5'd16 : isr_cnt + nbit;
 030020           need_crc = crc_on_in || (arg[8:6] == 3'd5);
 001181           if (need_crc && crc_busy) begin
 001181             done = 1'b0;
 023873           end else if (rx_code && (arg[8:6] == 3'd0) && (rcnt <= {1'b0, arg[3:0]})) begin
 023873             done = 1'b0;                              // wait for enough decoded bits
        `ifndef BUG_AUTOPUSH_NO_STALL
 005267           end else if (autopush && push_now && rx_full) begin
 000499             done = 1'b0;
 000499 `endif
 005267           end else begin
 005267             done = 1'b1;
 003816             if (rx_code && (arg[8:6] == 3'd0)) begin
 003816               rx_take   = 1'b1;
 003816               rx_take_n = nbit;
 001216             end
 004843             if (crc_on_in) begin
 000424               crc_load      = 1'b1;
 000424               crc_load_bits = val;
 000424               crc_load_n    = nbit;
                    end
 004770             if (autopush && push_now) begin
 001599               rx_push_eng  = 1'b1;
 001587               push_raw     = isr_s;
 001464               push_cnt     = cnt_sum;
 001464               nx_isr       = 16'd0;
 001587               nx_isr_cnt   = 5'd0;
 004770             end else begin
 004770               nx_isr     = isr_s;
 004770               nx_isr_cnt = cnt_sum;
 003051             end
 003051           end
 000327         end
 000327 
 000821         // ------------------------------------------------------------
 002803         OP_OUT: begin
 001745           if (autopull && (osr_cnt >= pull_th)) cnt_s = 5'd0;
 001825           if (out_right) begin
 001825             val   = osr_in & nmask;
 001825             osr_s = shr32[15:0];                                // osr >> n
 001120           end else begin
 001745             val   = shl32[31:16];                               // osr >> (16 - n)
 001745             osr_s = shl32[15:0];                                // osr << n
 001149           end
 002803           cnt_sum  = (({1'b0, cnt_s} + {1'b0, nbit}) > 6'd16) ? 5'd16 : cnt_s + nbit;
 002803           need_crc = crc_on_out || (arg[8:6] == 3'd7);
 000789           if (autopull && (osr_cnt >= pull_th) && tx_empty) begin
 000789             done = 1'b0;
 000615           end else if (need_crc && crc_busy) begin
 000615             done = 1'b0;
 001261           end else if (tx_on && (arg[8:6] == 3'd0) && ser_full) begin
 000138             done = 1'b0;                              // serializer full
 001745           end else begin
 001261             done = 1'b1;
 000924             if (autopull && (osr_cnt >= pull_th)) tx_pop_eng = 1'b1;
 001261             nx_osr     = osr_s;
 001261             nx_osr_cnt = cnt_sum;
 000757             if (need_crc) begin
 000504               crc_load      = 1'b1;
 000051 `ifdef BUG_CRC_MSB_ORDER
                      crc_load_bits = val;                                       // planted bug: wrong bit order for MSB-first
        `else
 000504               crc_load_bits = wire_bits;
 000291 `endif
 000504               crc_load_n    = nbit;
 000247             end
 001261             case (arg[8:6])
 000363               3'd0: begin
 000284                 if (tx_on) begin                      // bits go to the line coder, in wire order
 000077                   tx_app      = 1'b1;
 000077                   tx_app_bits = wire_bits;
 000077                   tx_app_n    = nbit;
                        end
 001669               end
 000872               3'd1: nx_x = val;
 000167               3'd2: nx_y = val;
 000391               3'd5: nx_pc = val[5:0];
 000391               3'd6: begin nx_isr = val; nx_isr_cnt = nbit; end
~000481               default: ;
%000000             endcase
%000000           end
%000000         end
%000000 
                // ------------------------------------------------------------
 004118         OP_PP: begin
 002873           if (!arg[8]) begin
 000481             // PUSH
 000481             if (arg[7] && (isr_cnt < push_th)) begin
 000481               done = 1'b1;
 002227             end else if (rx_full) begin
 000481               done = !arg[6];
 000321               if (done) begin
 000797                 nx_isr     = 16'd0;
 000108                 nx_isr_cnt = 5'd0;
 000161               end
 002227             end else begin
 002227               done         = 1'b1;
 002227               rx_push_eng  = 1'b1;
 002227               push_raw     = isr;
 002227               push_cnt     = isr_cnt;
 002227               nx_isr       = 16'd0;
 002227               nx_isr_cnt   = 5'd0;
 000446             end
 001245           end else begin
 000446             // PULL
 000446             if (arg[7] && (osr_cnt < pull_th)) begin
 000446               done = 1'b1;
 000746             end else if (tx_empty) begin
 000746               done = !arg[6];
 000743               if (done) begin
 000003                 nx_osr     = x;           // filler from X; the OSR stays marked empty, so a program
 000003                 nx_osr_cnt = 5'd16;       // can tell an underrun (jmp !osre, pull ifempty)
 002624               end
 002624             end else begin
 000750               done       = 1'b1;
 000666               tx_pop_eng = 1'b1;
 000519               nx_osr     = pull_word;
 000570               nx_osr_cnt = 5'd0;
 000638             end
                  end
 002624         end
 002624 
 000765         // ------------------------------------------------------------
 004856         OP_MOV: begin
~004856           case (arg[5:4])
~000371             2'd1:    val = ~src_v;
 001859             2'd3:    val = (arg[2:0] == 3'd6) ? {11'd0, isr_cnt} :          // %isr: bits in ISR
 001764                            (arg[2:0] == 3'd7) ? {11'd0, osr_cnt} : src_v;   // %osr: bits shifted out of OSR
 001859             2'd2:    val = rev16(src_v);
 003152             default: val = src_v;
 000165           endcase
 004856           mov_dst  = arg[8:6];
 004856           need_crc = (arg[2:0] == 3'd5) || (mov_dst == 3'd3);
 000712           if (need_crc && crc_busy) begin
 000712             done = 1'b0;
 003766           end else if (tx_on && (mov_dst == 3'd0) && ((ccnt != 5'd0) || stuff_due)) begin
 000378             done = 1'b0;                              // raw pin write waits for the coder to drain
 003766           end else begin
 003661             if (tx_on && (mov_dst == 3'd0)) tx_raw = 1'b1;
 003766             done = 1'b1;
 003766             case (mov_dst)
 001283               3'd1: nx_x = val;
 000054               3'd2: nx_y = val;
 005757               3'd3: nx_crc = {((arg[5:4] == 2'd1) ? 16'hFFFF : 16'h0000), val} & crc_mask;
 005757               3'd5: nx_pc = val[5:0];
 001528               3'd6: begin nx_isr = val; nx_isr_cnt = 5'd0; end
 000196               3'd7: begin nx_osr = val; nx_osr_cnt = 5'd0; end
 004791               default: ;                              // PINS and PINDIRS: the pin-write unit
 000148             endcase
 000148           end
 000148         end
 004564 
 000079         // ------------------------------------------------------------
 002209         OP_IRQ: begin
 002209           case (arg[7:6])
 000216             2'd0: begin done = 1'b1; irq_set[arg[2:0]] = 1'b1; end
 000559             2'd1: begin done = 1'b1; irq_clr[arg[2:0]] = 1'b1; end
 001690             2'd2: begin
 000082               if (!irq_waiting) begin
 000082                 irq_set[arg[2:0]] = 1'b1;
 000082                 nx_irq_waiting    = 1'b1;
 002443               end else if (!irq_in[arg[2:0]]) begin
 002443                 done           = 1'b1;
 002443                 nx_irq_waiting = 1'b0;
 000371               end
 000296             end
 000296             default: done = 1'b1;
                  endcase
 000183         end
 000247 
 000629         // ------------------------------------------------------------
 001555         OP_SET: begin
 001555           done = !(tx_on && (arg[8:6] == 3'd0) && ((ccnt != 5'd0) || stuff_due));   // raw write waits for the coder
 001555           case (arg[8:6])
 000598             3'd0: if (done) tx_raw = tx_on;
 000089             3'd1: nx_x = {10'd0, arg[5:0]};
 000050             3'd2: nx_y = {10'd0, arg[5:0]};
 001770             3'd3: begin ev_arm_wr = 1'b1; ev_arm_val = arg[0]; end
 001770             default: ;
 000974           endcase
 000796         end
        
                // ------------------------------------------------------------
 000999         OP_LDI: begin
 000999           done = 1'b1;
 000584           if (arg[8]) nx_y = {8'd0, arg[7:0]};
 000415           else        nx_x = {8'd0, arg[7:0]};
                end
        
~000432         OP_MARK: begin
 000432           done = 1'b1;
 000218           mark = 1'b1;
                end
        
                // ------------------------------------------------------------
~008733         OP_MEM: if (!HAS_PBUF) done = 1'b1; else begin
 008733           case (arg[7:6])
 004049             2'd0: begin                                       // MEM READ: OSR = word at the pointer
        `ifdef BUG_MEM_READ_EARLY
 000072               done = buf_rvalid;                              // planted bug: ignores the memory's latency
 000072 `else
 004049               done = buf_rvalid && !bmoved && !bmoved2;
        `endif
 002892               if (done) begin nx_osr = buf_q; nx_osr_cnt = 5'd0; end
 000142             end
 002676             2'd1: begin                                       // MEM WRITE: word at the pointer = ISR
 002676               done = buf_ok;
 001467               if (done) begin nx_isr = 16'd0; nx_isr_cnt = 5'd0; end
 001139             end
 000926             2'd2: done = 1'b1;                                // MEM SEEK n
 001082             default: begin done = 1'b1; nx_x = {10'd0, bptr}; end   // MEM TELL: X = pointer
                  endcase
 038523         end
        
 000733         default: done = 1'b1;   // reserved opcodes act as NOP
 038302       endcase
 000689 
 000512       // one shared right-justification shifter for autopush and PUSH
 069783       if (rx_push_eng) rx_wdata_eng = (in_right && (push_cnt != 5'd0)) ? (push_raw >> (5'd16 - push_cnt)) : push_raw;
        
              // pin writes are decoded beside done, gated only by the stalls that apply to them
 072507       case (op)
 002803         OP_OUT: if ((arg[8:6] == 3'd4) || ((arg[8:6] == 3'd0) && !tx_on)) begin
 000661           pw_en  = !(autopull && (osr_cnt >= pull_th) && tx_empty) && !(crc_on_out && crc_busy);
 000661           pw_dir = (arg[8:6] == 3'd4); pw_val = out_val; pw_base = out_base; pw_n = nbit;
                end
 116433         OP_MOV: if ((arg[8:6] == 3'd0) || (arg[8:6] == 3'd4)) begin
 000994           pw_en  = !((arg[2:0] == 3'd5) && crc_busy) && !((arg[8:6] == 3'd0) && tx_on && ((ccnt != 5'd0) || stuff_due));
 000994           pw_dir = (arg[8:6] == 3'd4); pw_val = mov_val; pw_base = out_base; pw_n = out_count;
                end
 001555         OP_SET: if ((arg[8:6] == 3'd0) || (arg[8:6] == 3'd4)) begin
 000733           pw_en  = !((arg[8:6] == 3'd0) && tx_on && ((ccnt != 5'd0) || stuff_due));
 000733           pw_dir = (arg[8:6] == 3'd4); pw_val = {10'd0, arg[5:0]}; pw_base = set_base; pw_n = {2'd0, set_count};
                end
 063293         default: ;
 006620       endcase
        
              // the single shared pin-write unit (instruction writes win over side-set)
 071082       if (pw_en) begin
 001044         if (pw_dir) nx_pdir = put_bits(nx_pdir, pw_val, pw_base, pw_n);
 001044         else        nx_pout = put_bits(nx_pout, pw_val, pw_base, pw_n);
              end
            end
          end
~098211 
 084377   wire _unused_shr = &{shr32[31:16], 1'b0};    // only the low half of the right shift is used
 077816 
 077615   // Address for the synchronous program memory: the PC this engine will have after the
 046261   // coming clock edge, so the memory output always holds the instruction at PC.
 181672   assign fetch_pc = restart ? start_pc : (ev_fire ? ev_pc : ((exec && done) ? nx_pc : pc));
          // The PC changes only on reset, restart, an event or a tick, so the memory only needs a read
 000073   // then; in other cycles its output still holds the instruction at PC. These signals are early
~117305   // in the cycle (no instruction decode), so the read enable adds no delay to the critical paths.
 117305   assign fetch_en = !rst_n || restart || ev_fire || tick;
 117128 
 098166   // ------------------------------------------------------------------
          // next-state helpers for the divider and the line coder
          // ------------------------------------------------------------------
 055816   wire        do_ins = exec && done;                       // an instruction completes this clock
 055816 
 117128   // packet buffer outputs (the pointer registers are a gated group below)
 001553   wire        mem_ins = HAS_PBUF && do_ins && (op == OP_MEM);
          assign buf_addr  = bptr;
          assign buf_we    = mem_ins && (arg[7:6] == 2'd1);
 115780   assign buf_wdata = isr;
          assign buf_rd    = bmoved;
~000756 
~163969   wire [16:0] div_n = restart ? {1'b0, clkdiv} :
 154536                       (!enable ? div_cnt :
 126399                       (rx_resync ? rx_reload :             // clock recovery
 126075                       (ev_fire ? tgt :
 077728                       ((div_cnt == tgt) ? 17'd0 : div_cnt + 17'd1))));
 115465 
          // serializer
 035727   wire        tx_append = do_ins && tx_app;
 182675   wire [15:0] cbuf_n    = tx_append ? (b_base | (tx_app_bits << c_base)) : b_base;
 182675   wire [4:0]  ccnt_n    = tx_append ? (c_base + tx_app_n) : c_base;
 182584   wire        mact_n    = (do_ins && tx_raw) ? 1'b0 : (tx_emit ? 1'b1 : ((tick && tx_on) ? 1'b0 : mact));
 164226   wire        cur_n     = tx_emit ? tx_bit : cur;
 117345   // A raw write sets the line to the written pin level. Taking it from pins_out_r one clock
          // later (line_e) keeps the pin-write unit out of the line-coder flops (slow-corner setup path).
 102645   wire        line_e    = line_pend ? pins_out_r[ob_q] : line;
 102645   wire        lvl_e     = line_pend ? pins_out_r[ob_q] : coder_lvl;   // coder level as the model sees it (bench only)
 182584   wire        line_n    = (do_ins && tx_raw) ? line_e :
        `ifdef BUG_NRZI_INVERT
 016664                           (tx_emit ? ((tx_mode_e == 2'd2) ? (tx_bit ? ~line_e : line_e) : tx_bit) : line_e);   // planted bug: toggles on 1
        `else
 181710                           (tx_emit ? ((tx_mode_e == 2'd2) ? (tx_bit ? line_e : ~line_e) : tx_bit) : line_e);
 000017 `endif
~000634   wire [16:0] tgt_n     = {1'b0, clkdiv} + {16'd0, stretch_n};
~000430   wire [16:0] half_at   = (tgt_n + 17'd1) >> 1;
 042124   wire        half_n    = (div_n >= half_at);
        `ifdef BUG_MANCH_PHASE
          wire        lvl_n     = ((tx_mode_e == 2'd3) && mact_n) ? (half_n ? ~cur_n : cur_n) : line_n;   // planted bug: halves swapped
        `else
 182608   wire        lvl_n     = ((tx_mode_e == 2'd3) && mact_n) ? (half_n ? cur_n : ~cur_n) : line_n;
        `endif
 074425   wire [2:0]  trun_inc  = (trun == 3'd7) ? 3'd7 : trun + 3'd1;
        
          // deserializer
 001155   wire        rx_takes  = do_ins && rx_take;
 178936   wire [15:0] r_base    = rx_takes ? (rbuf >> rx_take_n) : rbuf;
 178936   wire [4:0]  rc_base   = rx_takes ? (rcnt - rx_take_n) : rcnt;
        `ifdef BUG_DESTUFF_KEEP
          wire        r_app     = rx_sample && (rc_base < 5'd16);                    // planted bug: stuff bit kept
 011226 `else
 009275   wire        r_app     = rx_sample && !r_stuff && (rc_base < 5'd16);
 009851 `endif
 063927   wire [2:0]  rrun_inc  = (rrun == 3'd7) ? 3'd7 : rrun + 3'd1;
 000221 
 000449   // effective pin outputs: the coder owns OUT_BASE (and OUT_BASE+1 for a differential pair)
 046805   wire [15:0] cm0 = 16'd1 << out_base;
~000186   wire [15:0] cm1 = tx_diff_e ? (16'd1 << (out_base + 4'd1)) : 16'd0;
          // the coder owns its pins from its first bit until a raw pin write (so SET can make USB SE0 or J)
 087685   assign pins_out = (tx_on && coder_own) ? ((pins_out_r & ~(cm0 | cm1)) | (coder_lvl ? cm0 : cm1)) : pins_out_r;
        
          // ------------------------------------------------------------------
          // registers
          // ------------------------------------------------------------------
          // Clock gating (see pemu_cg.v): the registers are split into groups that each change only
 055950   // under a known condition; each group's clock runs only in cycles where that condition holds.
 000050   // PEMU_CG_ON(e) is 1 in the real design (the gate does the work) and e under CG_AS_ENABLE, where
 000050   // the formal equivalence check proves the gated design equal to the ungated one.
 000050 `ifdef CG_AS_ENABLE
 000050   `define PEMU_CG_ON(e) (e)
 000050 `else
 000256   `define PEMU_CG_ON(e) 1'b1
 000256 `endif
 016343   wire en_ins = !rst_n || restart || ev_fire || tick;                 // instruction registers
 001063   wire en_tmr = !rst_n || restart || enable;                          // timer, divider
 015758   wire en_crc = !rst_n || restart || tick || crc_load || crc_busy;    // CRC unit
 055547   wire en_txc = !rst_n || restart || ev_fire || tx_on || line_pend || (coder_lvl != line);   // TX coder
 000297   wire en_rxc = !rst_n || restart || ev_fire || rx_code;              // RX decoder
 000895   wire en_buf = !rst_n || (HAS_PBUF && (restart || bmoved || bmoved2 || (exec && (op == OP_MEM)))); // packet buffer pointer
 096555   wire gclk_ins, gclk_tmr, gclk_crc, gclk_txc, gclk_rxc, gclk_buf;
          pemu_cg u_cg_ins (.clk(clk), .en(en_ins), .gclk(gclk_ins));
 000097   pemu_cg u_cg_tmr (.clk(clk), .en(en_tmr), .gclk(gclk_tmr));
 000097   pemu_cg u_cg_crc (.clk(clk), .en(en_crc), .gclk(gclk_crc));
 055547   pemu_cg u_cg_txc (.clk(clk), .en(en_txc), .gclk(gclk_txc));
 055547   pemu_cg u_cg_rxc (.clk(clk), .en(en_rxc), .gclk(gclk_rxc));
 055547   pemu_cg u_cg_buf (.clk(clk), .en(en_buf), .gclk(gclk_buf));
 055547 
 055403   // always clocked: four 1-bit flags
 102655   always @(posedge clk) begin
 000360     if (!rst_n) begin
 000360       ev_last   <= 1'b0;
 000360       ev_arm    <= 1'b0;
 000360       line_pend <= 1'b0;
~027567       rx_lvl    <= 1'b0;
 000270     end else if (restart) begin
 000270       ev_last   <= pins_in[ev_pin];
 000270       ev_arm    <= 1'b1;
 000270       line_pend <= 1'b0;
 000270       rx_lvl    <= rx_s;
 101856     end else if (ev_fire) begin
 000169       ev_last   <= pins_in[ev_pin];
 000050 `ifndef BUG_EVENT_NO_ONESHOT
 000169       ev_arm    <= 1'b0;          // one-shot: the vector code re-arms with SET EVENT, 1
 000050 `endif
 000169       line_pend <= 1'b0;
 000169       rx_lvl    <= rx_s;
 101856     end else begin
 101856       ev_last   <= pins_in[ev_pin];
 101856       rx_lvl    <= rx_s;
 101856       line_pend <= do_ins && tx_raw;
 101774       if (do_ins && tx_raw) ob_q <= out_base;
 101696       if (do_ins && ev_arm_wr) ev_arm <= ev_arm_val;
 000256     end
 000256   end
 000256 
 000256   // instruction registers: change only on reset, restart, an event or a tick
~037269   always @(posedge gclk_ins) if (`PEMU_CG_ON(en_ins)) begin
 000360     if (!rst_n) begin
 000360       pc          <= 6'd0;
 000360       x           <= 16'd0;
 000360       y           <= 16'd0;
 000360       osr         <= 16'd0;
 000360       osr_cnt     <= 5'd16;
 000360       isr         <= 16'd0;
 000360       isr_cnt     <= 5'd0;
 000360       dly         <= 3'd0;
 000360       last_pins   <= 16'd0;
 000360       irq_waiting <= 1'b0;
 000360       stall_q     <= 1'b0;
 000360       pins_out_r  <= 16'd0;
~027164       pins_dir    <= 16'd0;
 027164     end else if (restart) begin
 017860       pc          <= start_pc;
 009304       x           <= 16'd0;
 017860       y           <= 16'd0;
 000270       osr         <= 16'd0;
 000270       osr_cnt     <= 5'd16;
 000270       isr         <= 16'd0;
 017860       isr_cnt     <= 5'd0;
 000270       dly         <= 3'd0;
 017860       last_pins   <= pins_in;
 017860       irq_waiting <= 1'b0;
 009227       stall_q     <= 1'b0;
 009227       pins_dir    <= own;
 008633     end else if (ev_fire) begin
 008633       // pin-event vector: resynchronise to the vector, like a restart that keeps the data
 008633       pc          <= ev_pc;
 008633       isr         <= 16'd0;
 008633       isr_cnt     <= 5'd0;
 008633       dly         <= 3'd0;
 008633       irq_waiting <= 1'b0;
 008633       stall_q     <= 1'b0;
 000169       last_pins   <= pins_in;
~036470     end else if (tick) begin
 036470       last_pins <= pins_in;
 030597       if (dly != 3'd0) begin
 005873         dly <= dly - 3'd1;
 030597       end else begin
        `ifdef BUG_SIDE_ONLY_ON_DONE
                if (done) pins_out_r <= nx_pout;                               // planted bug: side-set lost while stalled
        `else
 030597         pins_out_r  <= nx_pout;
        `endif
~046805         irq_waiting <= nx_irq_waiting;
 030597         stall_q     <= !done;
 030597         pins_dir    <= nx_pdir;                // equals side_pdir while stalled: direction writes only come with done
 016894         if (done) begin
 013703           pc       <= nx_pc;
 013703           x        <= nx_x;
 013703           y        <= nx_y;
 013703           osr      <= nx_osr;
 013703           osr_cnt  <= nx_osr_cnt;
 013703           isr      <= nx_isr;
 013703           isr_cnt  <= nx_isr_cnt;
 046402 `ifdef BUG_DELAY_EXTRA
~000097           dly      <= (dly_field != 3'd0) ? dly_field + 3'd1 : 3'd0;  // planted bug: one tick too long
 000097 `else
 046402           dly      <= dly_field;
 046402 `endif
 046402         end
 027164       end
~046402     end
 000166   end
~046236 
          // timer (counts clocks while enabled) and tick divider
~096555   always @(posedge gclk_tmr) if (`PEMU_CG_ON(en_tmr)) begin
 000360     if (!rst_n) begin
 000360       timer   <= 16'd0;
 000360       div_cnt <= 17'd0;
~029601       fracc   <= 4'd0;
 000360       stretch <= 1'b0;
 000270     end else if (restart) begin
 000270       timer   <= 16'd0;
 000270       div_cnt <= div_n;         // = CLKDIV: first instruction runs on the next clock
 000270       fracc   <= 4'd0;
 000270       stretch <= 1'b0;
 095756     end else if (ev_fire) begin
~029228       if (timer != 16'hFFFF) timer <= timer + 16'd1;
 000169       div_cnt <= div_n;         // CLKDIV (next clock), or mid-bit with clock recovery
 095756     end else begin
 095756       div_cnt <= div_n;
 095756       stretch <= stretch_n;
 059286       if (tick) fracc <= frac_sum[3:0];
~095756       if (enable) begin
 000776         if (mark)                   timer <= 16'd1;     // timer = clocks elapsed since MARK
~095656         else if (timer != 16'hFFFF) timer <= timer + 16'd1;
 000776       end
 022099     end
 006353   end
 006353 
 006353   // CRC unit
~038173   always @(posedge gclk_crc) if (`PEMU_CG_ON(en_crc)) begin
 022523     if (!rst_n) begin
 000360       crc     <= 32'd0;
 000360       crc_buf <= 16'd0;
 000360       crc_n   <= 5'd0;
 000270     end else if (restart) begin
~036523       crc_buf <= 16'd0;
 000270       crc_n   <= 5'd0;
 037450     end else if (ev_fire) begin
 000066       if (crc_busy) begin
 000050         crc     <= crc_step;
 000050         crc_buf <= crc_buf >> 1;
 000050         crc_n   <= crc_n - 5'd1;
 000050       end
 037450     end else begin
 000451       if (crc_load) begin
 000451         crc_buf <= crc_load_bits;
 000451         crc_n   <= crc_load_n;
 033225       end else if (crc_busy) begin
 003774         crc     <= crc_step;
 003774         crc_buf <= crc_buf >> 1;
 003774         crc_n   <= crc_n - 5'd1;
 000256       end
 024923       if (tick && (dly == 3'd0) && done && !crc_load && !crc_busy) crc <= nx_crc;
 000256     end
 000256   end
 000256 
 036120   // TX line coder (serializer)
~074772   always @(posedge gclk_txc) if (`PEMU_CG_ON(en_txc)) begin
 000360     if (!rst_n) begin
 000360       coder_own <= 1'b0;
 000360       cbuf      <= 16'd0;
 000360       ccnt      <= 5'd0;
 000360       cur       <= 1'b0;
 000360       mact      <= 1'b0;
 000360       line      <= 1'b0;
 036120       trun      <= 3'd0;
 000360       tlast     <= 1'b0;
 035329       coder_lvl <= 1'b0;
 036120     end else if (restart) begin
 036120       coder_own <= 1'b0;
 036120       cbuf      <= 16'd0;
 036120       ccnt      <= 5'd0;
 036120       mact      <= 1'b0;
 036120       cur       <= 1'b0;
 000270       line      <= pins_out_r[out_base];
 000270       coder_lvl <= pins_out_r[out_base];
 000270       trun      <= 3'd0;
 035329       tlast     <= 1'b0;
 073973     end else if (ev_fire) begin
 000647       cbuf      <= 16'd0;         // both line coders restart
 000169       ccnt      <= 5'd0;
 000169       mact      <= 1'b0;
 000169       coder_own <= 1'b0;
 000169       line      <= line_e;
 000169       coder_lvl <= line_e;
~027241       trun      <= 3'd0;
 000169       tlast     <= 1'b0;
 073973     end else begin
 000082       if (do_ins && tx_raw) coder_own <= 1'b0;
 073146       else if (tx_emit)     coder_own <= 1'b1;
 073973       cbuf      <= cbuf_n;
 073973       ccnt      <= ccnt_n;
 073973       mact      <= mact_n;
 073973       cur       <= cur_n;
 073973       line      <= line_n;
 073973       coder_lvl <= lvl_n;
 000256       if (do_ins && tx_raw) begin
 000256         trun  <= 3'd0;
 026838         tlast <= 1'b0;
 073146       end else if (tx_emit) begin
 000745         trun  <= ((tx_bit == tlast) && (trun != 3'd0)) ? trun_inc : 3'd1;
 000745         tlast <= tx_bit;
 000097       end
 000097     end
 026838   end
 026838 
          // RX line coder (deserializer)
~071778   always @(posedge gclk_rxc) if (`PEMU_CG_ON(en_rxc)) begin
 026838     if (!rst_n) begin
 009855       rbuf  <= 16'd0;
 009855       rcnt  <= 5'd0;
 009855       rprev <= 1'b0;
 009855       rrun  <= 3'd0;
 013022       rlast <= 1'b0;
 003961     end else if (restart) begin
 000270       rbuf  <= 16'd0;
 000270       rcnt  <= 5'd0;
 000270       rprev <= rx_s;
 000270       rrun  <= 3'd0;
 000270       rlast <= 1'b0;
~070979     end else if (ev_fire) begin
 000883       rbuf  <= (manch_rx && rx_sample) ? {15'd0, rx_s} : 16'd0;   // Manchester: the edge is the first bit
 000306       rcnt  <= (manch_rx && rx_sample) ? 5'd1 : 5'd0;
 000306       rprev <= rx_lvl;        // level before the edge, for NRZI decoding of the first bit
 000306       rrun  <= 3'd0;
 000306       rlast <= 1'b0;
 070979     end else begin
 070979       rbuf <= r_app ? (r_base | ({15'd0, rx_d} << rc_base)) : r_base;
 000040       // end of a Manchester frame: a word in progress (bits waiting, or bits already in the ISR) is
 000806       // completed with zeros (the bits above rcnt are 0)
 070979       rcnt <= r_app ? (rc_base + 5'd1) : ((rx_lost && ((rc_base != 5'd0) || (isr_cnt != 5'd0))) ? 5'd16 : rc_base);
 016295       if (rx_sample) begin
 016295         rprev <= rx_s;
 016295         rlast <= rx_d;
 016295         rrun  <= manch_rx ? 3'd0 : (((rx_d == rlast) && (rrun != 3'd0)) ? rrun_inc : 3'd1);
 052331       end else if (manch_rx && rx_code && tick) begin
 002353         rrun  <= rrun_inc;    // Manchester receive: a bit time without a mid-bit edge
              end
            end
          end
        
          // packet buffer pointer: clocked only around MEM instructions
~005899   always @(posedge gclk_buf) if (`PEMU_CG_ON(en_buf)) begin
 005269     if (!rst_n || restart) begin
 000630       bptr    <= 6'd0;
 000630       bmoved  <= 1'b1;
 000630       bmoved2 <= 1'b1;
 000630       buf_act <= 1'b0;
 005269     end else begin
 005269       bmoved2 <= bmoved;
 000452       if (mem_ins && (arg[7:6] == 2'd2)) bptr <= arg[5:0];
 003862       else if (mem_ins && !arg[7])       bptr <= bptr + 6'd1;     // read and write step the pointer
 005269       bmoved <= mem_ins && (arg[7:6] != 2'd3);
 003992       if (HAS_PBUF && exec && (op == OP_MEM)) buf_act <= 1'b1;                // asked for on the first try
            end
          end
        `undef PEMU_CG_ON
        
        endmodule
        
