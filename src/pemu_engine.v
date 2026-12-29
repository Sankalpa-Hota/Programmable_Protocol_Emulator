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
    input  wire        clk,
    input  wire        rst_n,

    // control from the host
    input  wire        enable,
    input  wire        restart,
    input  wire        fifo_clear,

    // configuration
    input  wire [15:0] clkdiv,
    input  wire [3:0]  clkfrac,      // fractional divider: average tick period = CLKDIV + 1 + CLKFRAC/16 clocks
    input  wire [7:0]  wrap_top,
    input  wire [7:0]  wrap_bot,
    input  wire [7:0]  start_pc,
    input  wire        tmr_tick,     // 1: the timer counts ticks, 0: clocks
    input  wire [3:0]  out_base,
    input  wire [4:0]  out_count,
    input  wire        out_phase,    // pins change half a tick after the instruction (bit boundary with RX_SYNC)
    input  wire        rel_start,    // restart releases the owned pins (open-drain buses) instead of driving them
    input  wire [3:0]  set_base,
    input  wire [2:0]  set_count,
    input  wire [3:0]  side_base,
    input  wire [1:0]  side_count,
    input  wire        side_dir,     // 1: side-set drives pin directions (open-drain clocks)
    input  wire [3:0]  in_base,
    input  wire [3:0]  jmp_pin,
    input  wire [13:0] shiftcfg,
    input  wire [31:0] poly,
    input  wire [15:0] own,          // owned pins: they become outputs on restart (unless rel_start)
    input  wire        ev_en,        // pin-event vector: when pin ev_pin changes to level ev_pol,
    input  wire        ev_pol,       //   the engine jumps to ev_pc from any state (waits, delays,
    input  wire [3:0]  ev_pin,       //   stalls), dropping partial ISR bits; registers, OSR and
    input  wire [7:0]  ev_pc,        //   FIFOs are kept; one-shot, re-armed by SET EVENT, 1
    input  wire [1:0]  ev_src,       // event: 0 pin, 1 time-out (timer >= Y, Y not 0), 2 stuffing violation, 3 pin or time-out
    // line coder (SETCFG[15:7])
    input  wire [1:0]  tx_mode,      // 0 off (OUT PINS writes pins), 1 serial, 2 NRZI, 3 Manchester
    input  wire        tx_diff,      // also drive pin OUT_BASE+1 with the complement
    input  wire [2:0]  stuff_n,      // 0 off, else bit stuffing after N bits (TX) / destuffing (RX)
    input  wire        stuff_any,    // 1: N equal bits (CAN rule), 0: N ones (USB rule)
    input  wire        rx_sync,      // re-align the divider to mid-bit on transitions of IN_BASE
    input  wire        rx_code,      // IN PINS reads the RX deserializer
    input  wire        rx_nrzi,      // NRZI-decode received bits (also implied by tx_mode = 2)

    // program memory (synchronous read: instr is the word at the fetch_pc of the previous clock)
    output wire [7:0]  fetch_pc,     // the PC after the coming edge, or the pointer for MEM on the own memory
    output wire        fetch_en,     // the PC can change at the next edge: read the program memory
    output wire        own_we,       // MEM WRITE OWN: write buf_wdata at fetch_pc
    output wire        own_acc,      // MEM READ / WRITE OWN uses the memory this clock
    input  wire [15:0] instr,
    output wire [7:0]  dbg_pc,

    // pins
    input  wire [15:0] pins_in,
    output wire [15:0] pins_out,
    output wire [15:0] pins_dir,

    // shared IRQ flags
    input  wire [7:0]  irq_in,
    output reg  [7:0]  irq_set,
    output reg  [7:0]  irq_clr,

    // host side of the FIFOs
    input  wire        tx_push,
    input  wire [15:0] tx_wdata,
    output wire        tx_full,
    output wire [3:0]  tx_level,     // words waiting in each FIFO
    output wire [3:0]  rx_level,
    input  wire        rx_pop,
    output wire [15:0] rx_rdata,
    output wire        rx_empty,

    // packet buffer: the program memory of the partner engine, lent while that engine is stopped
    output wire [7:0]  buf_addr,     // word address (the pointer)
    output wire        buf_we,       // MEM WRITE completes this clock
    output wire [15:0] buf_wdata,
    output reg         buf_act,      // a MEM instruction ran since restart: ask for the partner's memory
    output wire        buf_rd,       // the pointer moved: the lent memory must read the new word
    input  wire        buf_ok,       // the partner's memory takes buf_addr / buf_we this clock
    input  wire        buf_rvalid,   // buf_q (the top level's capture of the partner's memory output) is
                                     //   the word at buf_addr if the pointer has not moved for two clocks
    input  wire [15:0] buf_q,

    // debug / status
    output wire [15:0] dbg_x,
    output wire [31:0] dbg_crc,
    output wire        stalled,
    output wire        dly_pending
);

  // optional units: a unit left out sees a constant configuration and is pruned by synthesis
  wire [1:0]  tx_mode_e = (HAS_LINE_CODER || (tx_mode == 2'd0)) ? tx_mode : 2'd1;
  wire [2:0]  stuff_n_e = HAS_LINE_CODER ? stuff_n : 3'd0;
  wire        rx_nrzi_e = HAS_LINE_CODER ? rx_nrzi : 1'b0;
  wire        tx_diff_e = HAS_LINE_CODER ? tx_diff : 1'b0;
  wire [31:0] poly_e    = HAS_CRC ? poly : 32'd0;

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

  wire       out_right  = shiftcfg[0];
  wire       in_right   = shiftcfg[1];
  wire       autopull   = shiftcfg[2];
  wire       autopush   = shiftcfg[3];
  wire [4:0] pull_th    = (shiftcfg[7:4] == 4'd0) ? 5'd16 : {1'b0, shiftcfg[7:4]};
  wire [4:0] push_th    = (shiftcfg[11:8] == 4'd0) ? 5'd16 : {1'b0, shiftcfg[11:8]};
  wire       crc_on_out = HAS_CRC && shiftcfg[12];
  wire       crc_on_in  = HAS_CRC && shiftcfg[13];

  wire [3:0] op   = instr[15:12];
  wire [2:0] ds   = instr[11:9];
  wire [8:0] arg  = instr[8:0];
  wire [4:0] nbit = {1'b0, arg[3:0]} + 5'd1;   // 1..16 for IN / OUT
  // nbit ones (bit k set when arg[3:0] >= k): decoded from the field, no adder in front
  reg  [15:0] nmask;
  integer     nk;
  always @* for (nk = 0; nk < 16; nk = nk + 1) nmask[nk] = (arg[3:0] >= nk);

  // ------------------------------------------------------------------
  // state
  // ------------------------------------------------------------------
  reg [7:0]  pc;
  reg [7:0]  link;                 // return address of CALL
  reg        flag;                 // carry, borrow or bit test of the arithmetic instructions
  reg [1:0]  xt;                   // tick source: 0 divider, 1 rising, 2 falling, 3 both edges of JMP_PIN
  reg        jp_q;                 // JMP_PIN at the previous clock
  reg        tmo_q;                // the timer had reached Y
  reg        viol_q;               // a stuffed bit had the wrong value
  reg        mbusy;                // the own memory was used for data in the previous clock: instr is not an instruction
  reg        mread;                // ... for MEM READ OWN: instr is the word for the OSR
  reg [15:0] x;
  reg [15:0] y;
  reg [15:0] osr;
  reg [4:0]  osr_cnt;
  reg [15:0] isr;
  reg [4:0]  isr_cnt;
  reg [2:0]  dly;
  reg [16:0] div_cnt;              // 17 bits: a stretched period of the largest divider still fits
  reg [3:0]  fracc;                // fractional divider accumulator
  reg        stretch;              // this tick period is one clock longer
  reg        coder_own;            // the line coder drives its pins (until a raw pin write)
  reg [15:0] timer;
  reg [31:0] crc;
  reg [15:0] crc_buf;
  reg [4:0]  crc_n;
  reg [15:0] last_pins;
  reg        irq_waiting;
  reg        stall_q;
  reg        ev_last;              // event pin level at the previous clock
  reg        ev_arm;               // event vector armed (one-shot)
  reg [15:0] pins_out_r;           // pin values written by instructions and side-set
  reg [15:0] pins_dir_r;           // pin directions written by instructions and side-set
  reg [15:0] po_q, pd_q;           // pin values and directions as driven, with OUT_PHASE
  reg [7:0]  bptr;                 // packet buffer pointer
  reg        bmoved;               // the pointer changed at the last clock edge: buf_q is not yet its word
  reg        bmoved2;              // ... or at the edge before (the top level captures the word one clock later)
  // TX line coder: serializer
  reg [15:0] cbuf;                 // bits waiting, next bit in bit 0
  reg [4:0]  ccnt;
  reg        cur;                  // bit being sent (Manchester)
  reg        mact;                 // a coded bit period is in progress
  reg        line;                 // line level (NRZI state / idle level)
  reg [2:0]  trun;                 // run length of equal transmitted bits
  reg        tlast;
  reg        coder_lvl;            // registered coder output
  reg        line_pend;            // a raw pin write just set the line: its level is pins_out_r[ob_q]
  reg  [3:0] ob_q;                 // OUT_BASE of that raw write (OUT_BASE may change in the next clock)
  // RX line coder: deserializer
  reg [15:0] rbuf;                 // received bits, first in bit 0
  reg [4:0]  rcnt;
  reg        rprev;                // previous sample (NRZI decode)
  reg [2:0]  rrun;
  reg        rlast;
  reg        rx_lvl;               // IN_BASE level at the previous clock (clock recovery)

  assign dbg_pc      = pc;
  assign dbg_x       = x;
  assign dbg_crc     = crc;
  assign stalled     = stall_q;
  assign dly_pending = (dly != 3'd0);

  wire crc_busy = (crc_n != 5'd0);

  // ------------------------------------------------------------------
  // FIFOs
  // ------------------------------------------------------------------
  wire [15:0] tx_head;
  wire        tx_empty;
  wire        rx_full;
  reg         tx_pop_eng;
  reg         rx_push_eng;
  reg  [15:0] rx_wdata_eng;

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
  function [15:0] rev16;
    input [15:0] v;
    integer k;
    begin
      for (k = 0; k < 16; k = k + 1) rev16[k] = v[15-k];
    end
  endfunction

  // n ones from bit 0 up (all ones for n >= 16), as a thermometer code: bit k is (n > k).
  // Sixteen small comparators instead of a shifter and a subtractor.
  function [15:0] lowmask;
    input [4:0] n;
    integer k;
    begin
      for (k = 0; k < 16; k = k + 1) lowmask[k] = (n > k);
    end
  endfunction

  // rotate left: the upper half of {v, v} shifted left (no 16 - s subtractor)
  function [15:0] rotl16;
    input [15:0] v;
    input [3:0]  s;
    reg   [31:0] d;
    begin
      d      = {v, v} << s;
      rotl16 = d[31:16];
    end
  endfunction

  // write the low n bits of val into vec starting at position base (wrapping):
  // rotate the value and a mask of n ones by base, then merge
  function [15:0] put_bits;
    input [15:0] vec;
    input [15:0] val;
    input [3:0]  base;
    input [4:0]  n;
    reg   [15:0] m;
    begin
      m        = rotl16(lowmask(n), base);
      put_bits = (vec & ~m) | (rotl16(val, base) & m);
    end
  endfunction

  // pins rotated so that bit 0 is pin in_base
  wire [31:0] pins_dbl = {pins_in, pins_in};
  wire [15:0] pins_rot = pins_dbl[{1'b0, in_base} +: 16];

`ifdef BUG_NO_PULL_JUSTIFY
  wire [15:0] pull_word = tx_head;                                       // planted bug: no justification
`else
  wire [15:0] pull_word = out_right ? tx_head : (tx_head << (5'd16 - pull_th));
`endif

  // ------------------------------------------------------------------
  // tick generation
  // ------------------------------------------------------------------
  wire [16:0] tgt   = {1'b0, clkdiv} + {16'd0, stretch};   // last count of this tick period
  wire jp    = pins_in[jmp_pin];
  wire div_end = (div_cnt == tgt);
  wire tick  = enable && ((xt == 2'd0) ? div_end : ((jp != jp_q) && (jp ? xt[0] : xt[1])));
  wire [4:0]  frac_sum  = {1'b0, fracc} + {1'b0, clkfrac};
  wire        stretch_n = restart ? 1'b0 : (tick ? frac_sum[4] : stretch);
`ifdef BUG_EVENT_LEVEL
  wire ev_pin_hit = (pins_in[ev_pin] == ev_pol);                                   // planted bug: level, not edge
`else
  wire ev_pin_hit = (pins_in[ev_pin] == ev_pol) && (ev_last != ev_pol);
`endif
  wire ev_hit  = (((ev_src == 2'd0) || (ev_src == 2'd3)) && ev_pin_hit) || (ev_src[0] && tmo_q) ||
                 ((ev_src == 2'd2) && viol_q);
  wire ev_fire = enable && ev_en && ev_arm && ev_hit;
  // A stuffing violation keeps the time base, so the bits after it are sampled where they would have been;
  // a pin edge or a time-out goes back to the divider and runs the vector on the next clock.
  wire ev_keep = (ev_src == 2'd2);
`ifdef BUG_OWN_MEM_NO_WAIT
  wire exec  = tick && (dly == 3'd0) && !restart && !ev_fire;                      // planted bug: runs the data word
`else
  wire exec  = tick && (dly == 3'd0) && !restart && !ev_fire && !mbusy;
`endif

  // ---------------- line coder (combinational part) ----------------
  wire        tx_on     = (tx_mode_e != 2'd0);
`ifdef BUG_STUFF_LATE
  wire        stuff_due = (stuff_n_e != 3'd0) && (trun == stuff_n_e + 3'd1) && (stuff_any || tlast);   // planted bug
`else
  wire        stuff_due = (stuff_n_e != 3'd0) && (trun == stuff_n_e) && (stuff_any || tlast);
`endif
  wire        tx_emit   = tick && tx_on && !restart && !ev_fire && ((ccnt != 5'd0) || stuff_due);
  wire        tx_pop    = tx_emit && !stuff_due;
  wire        tx_bit    = stuff_due ? ~tlast : cbuf[0];
  wire [4:0]  c_base    = ccnt - {4'd0, tx_pop};
  // stall compares against n = arg + 1, with the arithmetic moved onto the registers so the
  // instruction field only meets one comparator
  wire [5:0]  push_k    = {1'b0, push_th} - {1'b0, isr_cnt} - 6'd1;       // IN reaches push_th when arg >= push_k
  wire        push_now  = push_k[5] || ({2'd0, arg[3:0]} >= push_k);
  wire        ser_full  = c_base[4] || ({1'b0, arg[3:0]} >= (5'd16 - c_base));   // c_base + n > 16
  wire [15:0] b_base    = tx_pop ? (cbuf >> 1) : cbuf;

  wire        rx_s      = pins_in[in_base];
  wire        manch_rx  = (tx_mode_e == 2'd3);
  wire        rx_d      = manch_rx ? rx_s :                                // Manchester: the level after the mid-bit edge
                          (((tx_mode_e == 2'd2) || rx_nrzi_e) ? (rx_s == rprev) : rx_s);   // NRZI: no change = 1
  wire        r_stuff   = !manch_rx && (stuff_n_e != 3'd0) && (rrun == stuff_n_e) && (stuff_any || rlast);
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
  wire [16:0] rx_win    = {1'b0, clkdiv} - {3'd0, clkdiv[15:2]};
`ifdef BUG_MANCH_RX_NO_WINDOW
  wire        rx_mid    = 1'b1;                                            // planted bug: boundary edges count too
`else
  wire        rx_mid    = !manch_rx || ev_fire || (rrun != 3'd0) || (div_cnt >= rx_win);
`endif
  wire        rx_resync = rx_sync && (rx_s != rx_lvl) && rx_mid;
  wire [16:0] rx_reload = manch_rx ? 17'd0 : {2'b0, clkdiv[15:1]};       // Manchester: restart at the edge
  wire        rx_sample = manch_rx ? (rx_resync && rx_code && !restart)
                                   : (tick && rx_code && !restart && !ev_fire);
  wire        rx_lost   = manch_rx && rx_code && (rrun >= 3'd2);           // two bit times without a mid-bit edge

  // side-set and delay split of the DS field
  wire [2:0] side_val  = ds >> (3 - side_count);
  wire [2:0] dly_mask  = 3'b111 >> side_count;
  wire [2:0] dly_field = ds & dly_mask;

  // ------------------------------------------------------------------
  // CRC step (1 bit per clock, reflected form)
  // ------------------------------------------------------------------
  // CRC width follows the polynomial: in reflected form the top set bit of POLY is
  // bit (width - 1), so smearing it to the right gives the mask of used CRC bits.
  // crc_mask[i] = OR of poly_e[31:i], built as a chain (31 two-input ORs; POLY is configuration,
  // so the chain's depth does not matter).
  wire [31:0] crc_mask;
  assign crc_mask[31] = poly_e[31];
  genvar gm;
  generate
    for (gm = 0; gm < 31; gm = gm + 1) begin : g_crc_mask
      assign crc_mask[gm] = crc_mask[gm + 1] | poly_e[gm];
    end
  endgenerate
  wire [31:0] crc_step = ((crc >> 1) ^ (((crc[0] ^ crc_buf[0]) != 1'b0) ? poly_e : 32'd0)) & crc_mask;

  // ------------------------------------------------------------------
  // execute (combinational)
  // ------------------------------------------------------------------
  reg        done;
  reg [7:0]  nx_pc;
  reg [7:0]  nx_link;
  reg        nx_flag;
  reg [1:0]  nx_xt;
  // arithmetic unit: one adder for ADD, SUB and CMP
  reg [15:0] alu_a, alu_b, alu_r;
  reg [16:0] alu_sum;
  reg        alu_sub;
  reg [15:0] nx_x, nx_y, nx_osr, nx_isr;
  reg [4:0]  nx_osr_cnt, nx_isr_cnt;
  reg [15:0] nx_pout, nx_pdir, side_pdir;
  reg [31:0] nx_crc;
  reg        crc_load;
  reg [15:0] crc_load_bits;
  reg [4:0]  crc_load_n;
  reg        mark;
  reg        nx_irq_waiting;

  // scratch values
  reg [15:0] src_v;
  reg [15:0] val;
  reg [15:0] osr_s;
  reg [4:0]  cnt_s;
  reg [4:0]  cnt_sum;
  reg [15:0] isr_s;
  reg        need_crc;
  reg        cond;
  reg [3:0]  wpin;
  reg [2:0]  mov_dst;
  // one shared pin-write unit for OUT / MOV / SET to pins or pin directions
  reg [15:0] side_res;
  // shared shift datapath (OUT and IN never execute in the same tick)
  reg [15:0] osr_in;               // OSR after an autopull refill (OUT)
  reg [15:0] in_val;               // IN source bits, masked to n
  reg [31:0] shl32;                // {16'b0, OSR or ISR} << n
  reg [31:0] shr32;                // {0, OSR} or {IN bits, ISR} >> n
  reg [15:0] wire_bits;            // OUT bits in the order they leave (CRC feed, serializer)
  reg [15:0] push_raw;             // word to push, before right-justification
  reg [4:0]  push_cnt;
  // line coder requests from the instruction being executed
  reg        tx_app;               // OUT PINS appends bits to the serializer
  reg [15:0] tx_app_bits;
  reg [4:0]  tx_app_n;
  reg        tx_raw;               // SET / MOV PINS wrote the coder pin directly
  reg        rx_take;              // IN PINS takes bits from the deserializer
  reg [4:0]  rx_take_n;
  reg        ev_arm_wr;            // SET EVENT
  reg        ev_arm_val;
  reg        pw_en;
  reg        pw_dir;
  reg [15:0] pw_val;
  reg [15:0] out_val;              // OUT value, for the pin-write unit
  reg [15:0] mov_val;              // MOV value, for the pin-write unit
  reg [3:0]  pw_base;
  reg [4:0]  pw_n;

  always @* begin
    done           = 1'b0;
`ifdef BUG_WRAP_IGNORED
    nx_pc          = pc + 8'd1;                                          // planted bug: no wrap
`else
    nx_pc          = (pc == wrap_top) ? wrap_bot : pc + 8'd1;
`endif
    nx_link        = link;
    nx_flag        = flag;
    nx_xt          = xt;
    nx_x           = x;
    nx_y           = y;
    nx_osr         = osr;
    nx_osr_cnt     = osr_cnt;
    nx_isr         = isr;
    nx_isr_cnt     = isr_cnt;
    nx_pout        = pins_out_r;
    nx_pdir        = pins_dir_r;
    side_pdir      = pins_dir_r;
    nx_crc         = crc;
    crc_load       = 1'b0;
    crc_load_bits  = 16'd0;
    crc_load_n     = 5'd0;
    mark           = 1'b0;
    nx_irq_waiting = irq_waiting;
    side_res       = 16'd0;
    tx_app         = 1'b0;
    tx_app_bits    = 16'd0;
    tx_app_n       = 5'd0;
    tx_raw         = 1'b0;
    rx_take        = 1'b0;
    rx_take_n      = 5'd0;
    ev_arm_wr      = 1'b0;
    ev_arm_val     = 1'b0;
    pw_en          = 1'b0;
    pw_dir         = 1'b0;
    pw_val         = 16'd0;
    pw_base        = 4'd0;
    pw_n           = 5'd0;
    irq_set        = 8'd0;
    irq_clr        = 8'd0;
    tx_pop_eng     = 1'b0;
    rx_push_eng    = 1'b0;
    rx_wdata_eng   = 16'd0;
    src_v          = 16'd0;
    val            = 16'd0;
    osr_s          = osr;
    cnt_s          = osr_cnt;
    cnt_sum        = 5'd0;
    isr_s          = isr;
    need_crc       = 1'b0;
    cond           = 1'b0;
    wpin           = 4'd0;
    mov_dst        = 3'd0;

    // common source selector for IN and MOV
    case (((op == OP_MOV) || (op == OP_ALU)) ? arg[2:0] : arg[8:6])
      3'd0: src_v = pins_rot;
      3'd1: src_v = x;
      3'd2: src_v = y;
      3'd3: src_v = 16'd0;
      3'd4: src_v = timer;
      3'd5: src_v = crc[15:0];
      3'd6: src_v = isr;
      3'd7: src_v = osr;
    endcase

    // ---- shared datapath, computed once for the current instruction ----
    osr_in    = (autopull && (osr_cnt >= pull_th)) ? pull_word : osr;
    in_val    = ((rx_code && (arg[8:6] == 3'd0)) ? rbuf : src_v) & nmask;
    // shift by nbit = arg + 1 as a fixed 1-bit shift then a shift by arg: the shifter's
    // select lines come straight from the instruction field, not through an adder
    shl32     = {15'd0, (op == OP_OUT) ? osr_in : isr, 1'b0} << arg[3:0];
    shr32     = {1'b0, ((op == OP_OUT) ? {16'd0, osr_in} : {in_val, isr}) >> 1} >> arg[3:0];
    wire_bits = out_right ? (osr_in & nmask) : (rev16(osr_in) & nmask);
    out_val   = out_right ? (osr_in & nmask) : shl32[31:16];
    case (arg[5:4])
      2'd1:    mov_val = ~src_v;
      2'd3:    mov_val = (arg[2:0] == 3'd6) ? {11'd0, isr_cnt} : (arg[2:0] == 3'd7) ? {11'd0, osr_cnt} : src_v;
      2'd2:    mov_val = rev16(src_v);
      default: mov_val = src_v;
    endcase
    push_raw  = 16'd0;
    push_cnt  = 5'd0;
    alu_a     = arg[5] ? y : x;
    alu_b     = arg[4] ? {12'd0, arg[3:0]} : src_v;
    alu_sub   = (arg[8:6] != 3'd0);
    alu_sum   = {1'b0, alu_a} + {1'b0, alu_b ^ {16{alu_sub}}} + {16'd0, alu_sub};
    case (arg[8:6])
      3'd2:    alu_r = alu_a & alu_b;
      3'd3:    alu_r = alu_a | alu_b;
      3'd4:    alu_r = alu_a ^ alu_b;
      3'd6:    alu_r = {1'b0, alu_b[15:1]};
      default: alu_r = alu_sum[15:0];
    endcase

    if (exec) begin
      // side-set is applied every time the instruction is tried
      side_res = put_bits(side_dir ? pins_dir_r : pins_out_r, {13'd0, side_val}, side_base, {3'd0, side_count});
      if (side_dir) side_pdir = side_res;
      else          nx_pout   = side_res;
      nx_pdir = side_pdir;

      case (op)
        // ------------------------------------------------------------
        OP_JMP: begin
          done = 1'b1;
          case (arg[8:6])
            3'd0: cond = 1'b1;
            3'd1: cond = (x == 16'd0);
`ifdef BUG_XDEC_BEFORE_TEST
            3'd2: begin cond = (x != 16'd1); nx_x = x - 16'd1; end   // planted bug: tests the decremented value
`else
            3'd2: begin cond = (x != 16'd0); nx_x = x - 16'd1; end
`endif
            3'd3: cond = (y == 16'd0);
            3'd4: begin cond = (y != 16'd0); nx_y = y - 16'd1; end
            3'd5: cond = (x != y);
            3'd6: cond = pins_in[jmp_pin];
`ifdef BUG_OSRE_COND
            3'd7: cond = (osr_cnt <= pull_th);                          // planted bug: off by one
`else
            3'd7: cond = (osr_cnt < pull_th);
`endif
          endcase
          if (cond) nx_pc = {pc[7:6], arg[5:0]};      // in the 64-word page of the jump
        end

        // ------------------------------------------------------------
        OP_WAIT: begin
          case (arg[7:6])
            2'd0: begin
              wpin = arg[3:0];
              done = (pins_in[wpin] == arg[8]);
            end
            2'd1: begin
              wpin = in_base + arg[3:0];
              done = (pins_in[wpin] == arg[8]);
            end
            2'd2: begin
              done = (irq_in[arg[2:0]] == arg[8]);
`ifndef BUG_IRQ_WAIT_NO_CLEAR
              if (done && arg[8]) irq_clr[arg[2:0]] = 1'b1;
`endif
            end
            2'd3: begin
              wpin = in_base + arg[3:0];
`ifdef BUG_EDGE_AS_LEVEL
              done = (pins_in[wpin] == arg[8]);                         // planted bug: level, not edge
`else
              done = (last_pins[wpin] != arg[8]) && (pins_in[wpin] == arg[8]);
`endif
            end
          endcase
        end

        // ------------------------------------------------------------
        OP_IN: begin
          val = in_val;                                         // pins / X / Y / ... or decoded line bits
          if (in_right) isr_s = shr32[15:0];                    // (isr >> n) | (val << (16 - n))
          else          isr_s = shl32[15:0] | val;              // (isr << n) | val
          cnt_sum = (({1'b0, isr_cnt} + {1'b0, nbit}) > 6'd16) ? 5'd16 : isr_cnt + nbit;
          need_crc = crc_on_in || (arg[8:6] == 3'd5);
          if (need_crc && crc_busy) begin
            done = 1'b0;
          end else if (rx_code && (arg[8:6] == 3'd0) && (rcnt <= {1'b0, arg[3:0]})) begin
            done = 1'b0;                              // wait for enough decoded bits
`ifndef BUG_AUTOPUSH_NO_STALL
          end else if (autopush && push_now && rx_full) begin
            done = 1'b0;
`endif
          end else begin
            done = 1'b1;
            if (rx_code && (arg[8:6] == 3'd0)) begin
              rx_take   = 1'b1;
              rx_take_n = nbit;
            end
            if (crc_on_in) begin
              crc_load      = 1'b1;
              crc_load_bits = val;
              crc_load_n    = nbit;
            end
            if (autopush && push_now) begin
              rx_push_eng  = 1'b1;
              push_raw     = isr_s;
              push_cnt     = cnt_sum;
              nx_isr       = 16'd0;
              nx_isr_cnt   = 5'd0;
            end else begin
              nx_isr     = isr_s;
              nx_isr_cnt = cnt_sum;
            end
          end
        end

        // ------------------------------------------------------------
        OP_OUT: begin
          if (autopull && (osr_cnt >= pull_th)) cnt_s = 5'd0;
          if (out_right) begin
            val   = osr_in & nmask;
            osr_s = shr32[15:0];                                // osr >> n
          end else begin
            val   = shl32[31:16];                               // osr >> (16 - n)
            osr_s = shl32[15:0];                                // osr << n
          end
          cnt_sum  = (({1'b0, cnt_s} + {1'b0, nbit}) > 6'd16) ? 5'd16 : cnt_s + nbit;
          need_crc = crc_on_out || (arg[8:6] == 3'd7);
          if (autopull && (osr_cnt >= pull_th) && tx_empty) begin
            done = 1'b0;
          end else if (need_crc && crc_busy) begin
            done = 1'b0;
          end else if (tx_on && (arg[8:6] == 3'd0) && ser_full) begin
            done = 1'b0;                              // serializer full
          end else begin
            done = 1'b1;
            if (autopull && (osr_cnt >= pull_th)) tx_pop_eng = 1'b1;
            nx_osr     = osr_s;
            nx_osr_cnt = cnt_sum;
            if (need_crc) begin
              crc_load      = 1'b1;
`ifdef BUG_CRC_MSB_ORDER
              crc_load_bits = val;                                       // planted bug: wrong bit order for MSB-first
`else
              crc_load_bits = wire_bits;
`endif
              crc_load_n    = nbit;
            end
            case (arg[8:6])
              3'd0: begin
                if (tx_on) begin                      // bits go to the line coder, in wire order
                  tx_app      = 1'b1;
                  tx_app_bits = wire_bits;
                  tx_app_n    = nbit;
                end
              end
              3'd1: nx_x = val;
              3'd2: nx_y = val;
              3'd5: nx_pc = val[7:0];
              3'd6: begin nx_isr = val; nx_isr_cnt = nbit; end
              default: ;
            endcase
          end
        end

        // ------------------------------------------------------------
        OP_PP: begin
          if (!arg[8]) begin
            // PUSH
            if (arg[7] && (isr_cnt < push_th)) begin
              done = 1'b1;
            end else if (rx_full) begin
              done = !arg[6];
              if (done) begin
                nx_isr     = 16'd0;
                nx_isr_cnt = 5'd0;
              end
            end else begin
              done         = 1'b1;
              rx_push_eng  = 1'b1;
              push_raw     = isr;
              push_cnt     = isr_cnt;
              nx_isr       = 16'd0;
              nx_isr_cnt   = 5'd0;
            end
          end else begin
            // PULL
            if (arg[7] && (osr_cnt < pull_th)) begin
              done = 1'b1;
            end else if (tx_empty) begin
              done = !arg[6];
              if (done) begin
                nx_osr     = x;           // filler from X; the OSR stays marked empty, so a program
                nx_osr_cnt = 5'd16;       // can tell an underrun (jmp !osre, pull ifempty)
              end
            end else begin
              done       = 1'b1;
              tx_pop_eng = 1'b1;
              nx_osr     = pull_word;
              nx_osr_cnt = 5'd0;
            end
          end
        end

        // ------------------------------------------------------------
        OP_MOV: begin
          case (arg[5:4])
            2'd1:    val = ~src_v;
            2'd3:    val = (arg[2:0] == 3'd6) ? {11'd0, isr_cnt} :          // %isr: bits in ISR
                           (arg[2:0] == 3'd7) ? {11'd0, osr_cnt} : src_v;   // %osr: bits shifted out of OSR
            2'd2:    val = rev16(src_v);
            default: val = src_v;
          endcase
          mov_dst  = arg[8:6];
          need_crc = (arg[2:0] == 3'd5) || (mov_dst == 3'd3);
          if (need_crc && crc_busy) begin
            done = 1'b0;
          end else if (tx_on && (mov_dst == 3'd0) && ((ccnt != 5'd0) || stuff_due)) begin
            done = 1'b0;                              // raw pin write waits for the coder to drain
          end else begin
            if (tx_on && (mov_dst == 3'd0)) tx_raw = 1'b1;
            done = 1'b1;
            case (mov_dst)
              3'd1: nx_x = val;
              3'd2: nx_y = val;
              3'd3: nx_crc = {((arg[5:4] == 2'd1) ? 16'hFFFF : 16'h0000), val} & crc_mask;
              3'd5: nx_pc = val[7:0];
              3'd6: begin nx_isr = val; nx_isr_cnt = 5'd0; end
              3'd7: begin nx_osr = val; nx_osr_cnt = 5'd0; end
              default: ;                              // PINS and PINDIRS: the pin-write unit
            endcase
          end
        end

        // ------------------------------------------------------------
        OP_IRQ: begin
          case (arg[7:6])
            2'd0: begin done = 1'b1; irq_set[arg[2:0]] = 1'b1; end
            2'd1: begin done = 1'b1; irq_clr[arg[2:0]] = 1'b1; end
            2'd2: begin
              if (!irq_waiting) begin
                irq_set[arg[2:0]] = 1'b1;
                nx_irq_waiting    = 1'b1;
              end else if (!irq_in[arg[2:0]]) begin
                done           = 1'b1;
                nx_irq_waiting = 1'b0;
              end
            end
            default: done = 1'b1;
          endcase
        end

        // ------------------------------------------------------------
        OP_SET: begin
          done = !(tx_on && (arg[8:6] == 3'd0) && ((ccnt != 5'd0) || stuff_due));   // raw write waits for the coder
          case (arg[8:6])
            3'd0: if (done) tx_raw = tx_on;
            3'd1: nx_x = {10'd0, arg[5:0]};
            3'd2: nx_y = {10'd0, arg[5:0]};
            3'd3: begin ev_arm_wr = 1'b1; ev_arm_val = arg[0]; end
            3'd5: nx_xt = arg[1:0];
            default: ;
          endcase
        end

        // ------------------------------------------------------------
        OP_LDI: begin
          done = 1'b1;
          if (arg[8]) nx_y = {8'd0, arg[7:0]};
          else        nx_x = {8'd0, arg[7:0]};
        end

        OP_MARK: begin
          done = 1'b1;
          mark = 1'b1;
        end

        // ------------------------------------------------------------
        OP_MEM: if (!HAS_PBUF) done = 1'b1; else if (arg[8] && !arg[7]) begin
          // the engine's own memory (own_acc below): a read reaches the OSR one clock later
          done = 1'b1;
          if (arg[6]) begin nx_isr = 16'd0; nx_isr_cnt = 5'd0; end
        end else begin
          case (arg[7:6])
            2'd0: begin                                       // MEM READ: OSR = word at the pointer
`ifdef BUG_MEM_READ_EARLY
              done = buf_rvalid;                              // planted bug: ignores the memory's latency
`else
              done = buf_rvalid && !bmoved && !bmoved2;
`endif
              if (done) begin nx_osr = buf_q; nx_osr_cnt = 5'd0; end
            end
            2'd1: begin                                       // MEM WRITE: word at the pointer = ISR
              done = buf_ok;
              if (done) begin nx_isr = 16'd0; nx_isr_cnt = 5'd0; end
            end
            2'd2: done = 1'b1;                                // MEM SEEK n
            default: begin done = 1'b1; if (!arg[0]) nx_x = {8'd0, bptr}; end   // MEM TELL: X = pointer; or SEEK X
          endcase
        end

        // ------------------------------------------------------------
        OP_FAR: begin
          done  = 1'b1;
          if (arg[8]) nx_link = nx_pc;
          nx_pc = arg[7:0];
        end

        OP_ALU: begin
          done = !(!arg[4] && (arg[2:0] == 3'd5) && crc_busy);
          if ((arg[8:6] != 3'd5) && (arg[8:6] != 3'd7)) begin
            if (arg[5]) nx_y = alu_r; else nx_x = alu_r;
          end
          case (arg[8:6])
            3'd0:       nx_flag = alu_sum[16];
`ifdef BUG_BORROW_INVERT
            3'd1, 3'd5: nx_flag = alu_sum[16];                          // planted bug: carry, not borrow
`else
            3'd1, 3'd5: nx_flag = !alu_sum[16];
`endif
            3'd6:       nx_flag = alu_b[0];
            3'd7:       nx_flag = |(alu_a & alu_b);
            default: ;
          endcase
        end

        OP_JX: begin
          done = 1'b1;
          case (arg[8:6])
            3'd1:    cond = flag;
            3'd2:    cond = !flag;
            3'd3:    cond = !jp;
            3'd4:    cond = tx_empty;
            3'd5:    cond = rx_full;
            3'd6:    cond = (isr_cnt == 5'd0);
            default: cond = 1'b0;
          endcase
          if (arg[8:6] == 3'd0) nx_pc = link;                           // RET
          else if (cond)        nx_pc = {pc[7:6], arg[5:0]};
        end

        default: done = 1'b1;   // reserved opcodes act as NOP
      endcase

      // one shared right-justification shifter for autopush and PUSH
      if (rx_push_eng) rx_wdata_eng = (in_right && (push_cnt != 5'd0)) ? (push_raw >> (5'd16 - push_cnt)) : push_raw;

      // pin writes are decoded beside done, gated only by the stalls that apply to them
      case (op)
        OP_OUT: if ((arg[8:6] == 3'd4) || ((arg[8:6] == 3'd0) && !tx_on)) begin
          pw_en  = !(autopull && (osr_cnt >= pull_th) && tx_empty) && !(crc_on_out && crc_busy);
          pw_dir = (arg[8:6] == 3'd4); pw_val = out_val; pw_base = out_base; pw_n = nbit;
        end
        OP_MOV: if ((arg[8:6] == 3'd0) || (arg[8:6] == 3'd4)) begin
          pw_en  = !((arg[2:0] == 3'd5) && crc_busy) && !((arg[8:6] == 3'd0) && tx_on && ((ccnt != 5'd0) || stuff_due));
          pw_dir = (arg[8:6] == 3'd4); pw_val = mov_val; pw_base = out_base; pw_n = out_count;
        end
        OP_SET: if ((arg[8:6] == 3'd0) || (arg[8:6] == 3'd4)) begin
          pw_en  = !((arg[8:6] == 3'd0) && tx_on && ((ccnt != 5'd0) || stuff_due));
          pw_dir = (arg[8:6] == 3'd4); pw_val = {10'd0, arg[5:0]}; pw_base = set_base; pw_n = {2'd0, set_count};
        end
        default: ;
      endcase

      // the single shared pin-write unit (instruction writes win over side-set)
      if (pw_en) begin
        if (pw_dir) nx_pdir = put_bits(nx_pdir, pw_val, pw_base, pw_n);
        else        nx_pout = put_bits(nx_pout, pw_val, pw_base, pw_n);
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
  assign fetch_pc = own_acc ? bptr : restart ? start_pc : (ev_fire ? ev_pc : ((exec && done) ? nx_pc : pc));
  // The PC changes only on reset, restart, an event or a tick, so the memory only needs a read
  // then; in other cycles its output still holds the instruction at PC. These signals are early
  // in the cycle (no instruction decode), so the read enable adds no delay to the critical paths.
  assign fetch_en = !rst_n || restart || ev_fire || tick || mbusy;

  // ------------------------------------------------------------------
  // next-state helpers for the divider and the line coder
  // ------------------------------------------------------------------
  wire        do_ins = exec && done;                       // an instruction completes this clock

  // packet buffer outputs (the pointer registers are a gated group below)
  wire        mem_ins = HAS_PBUF && do_ins && (op == OP_MEM);
  assign buf_addr  = bptr;
  assign buf_we    = mem_ins && !arg[8] && (arg[7:6] == 2'd1);
  assign buf_wdata = isr;
  assign buf_rd    = bmoved;

  wire [16:0] div_n = restart ? {1'b0, clkdiv} :
                      (!enable ? div_cnt :
                      (rx_resync ? rx_reload :             // clock recovery
                      ((ev_fire && !ev_keep) ? tgt :
                      (tick ? 17'd0 : (((xt != 2'd0) && div_end) ? div_cnt : div_cnt + 17'd1)))));

  // serializer
  wire        tx_append = do_ins && tx_app;
  wire [15:0] cbuf_n    = tx_append ? (b_base | (tx_app_bits << c_base)) : b_base;
  wire [4:0]  ccnt_n    = tx_append ? (c_base + tx_app_n) : c_base;
  wire        mact_n    = (do_ins && tx_raw) ? 1'b0 : (tx_emit ? 1'b1 : ((tick && tx_on) ? 1'b0 : mact));
  wire        cur_n     = tx_emit ? tx_bit : cur;
  // A raw write sets the line to the written pin level. Taking it from pins_out_r one clock
  // later (line_e) keeps the pin-write unit out of the line-coder flops (slow-corner setup path).
  wire        line_e    = line_pend ? pins_out_r[ob_q] : line;
  wire        lvl_e     = line_pend ? pins_out_r[ob_q] : coder_lvl;   // coder level as the model sees it (bench only)
  wire        line_n    = (do_ins && tx_raw) ? line_e :
`ifdef BUG_NRZI_INVERT
                          (tx_emit ? ((tx_mode_e == 2'd2) ? (tx_bit ? ~line_e : line_e) : tx_bit) : line_e);   // planted bug: toggles on 1
`else
                          (tx_emit ? ((tx_mode_e == 2'd2) ? (tx_bit ? line_e : ~line_e) : tx_bit) : line_e);
`endif
  wire [16:0] tgt_n     = {1'b0, clkdiv} + {16'd0, stretch_n};
  wire [16:0] half_at   = (tgt_n + 17'd1) >> 1;
  wire        half_n    = (div_n >= half_at);
`ifdef BUG_MANCH_PHASE
  wire        lvl_n     = ((tx_mode_e == 2'd3) && mact_n) ? (half_n ? ~cur_n : cur_n) : line_n;   // planted bug: halves swapped
`else
  wire        lvl_n     = ((tx_mode_e == 2'd3) && mact_n) ? (half_n ? cur_n : ~cur_n) : line_n;
`endif
  wire [2:0]  trun_inc  = (trun == 3'd7) ? 3'd7 : trun + 3'd1;

  // deserializer
  wire        rx_takes  = do_ins && rx_take;
  wire [15:0] r_base    = rx_takes ? (rbuf >> rx_take_n) : rbuf;
  wire [4:0]  rc_base   = rx_takes ? (rcnt - rx_take_n) : rcnt;
`ifdef BUG_DESTUFF_KEEP
  wire        r_app     = rx_sample && (rc_base < 5'd16);                    // planted bug: stuff bit kept
`else
  wire        r_app     = rx_sample && !r_stuff && (rc_base < 5'd16);
`endif
  wire [2:0]  rrun_inc  = (rrun == 3'd7) ? 3'd7 : rrun + 3'd1;

  // effective pin outputs: the coder owns OUT_BASE (and OUT_BASE+1 for a differential pair)
  wire [15:0] cm0 = 16'd1 << out_base;
  wire [15:0] cm1 = tx_diff_e ? (16'd1 << (out_base + 4'd1)) : 16'd0;
  // the coder owns its pins from its first bit until a raw pin write (so SET can make USB SE0 or J)
  wire [15:0] pins_out_c = (tx_on && coder_own) ? ((pins_out_r & ~(cm0 | cm1)) | (coder_lvl ? cm0 : cm1)) : pins_out_r;

  // Output phase (OUT_PHASE). The pins take the new values only when the divider is half a tick past the
  // instruction. With RX_SYNC the ticks sit mid-bit, so this is the bit boundary of the received clock: a
  // receiver can answer in a bit slot (CAN ACK) from the slot's start. Off (the default), the registers are
  // not clocked and the pins follow the engine directly, as before.
`ifdef BUG_OUT_PHASE_EVERY_CLOCK
  wire        ph_half  = 1'b1;                                         // planted bug: no half-tick wait
`else
  wire        ph_half  = (div_cnt == {2'b0, clkdiv[15:1]});
`endif
  wire        en_pin   = !rst_n || (out_phase && (!enable || restart || ph_half));
  assign pins_out = out_phase ? po_q : pins_out_c;
  assign pins_dir = out_phase ? pd_q : pins_dir_r;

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
  wire en_ins = !rst_n || restart || ev_fire || tick || mread;                 // instruction registers
  wire en_tmr = !rst_n || restart || enable;                          // timer, divider
  wire en_crc = !rst_n || restart || tick || crc_load || crc_busy;    // CRC unit
  wire en_txc = !rst_n || restart || ev_fire || tx_on || line_pend || (coder_lvl != line);   // TX coder
  wire en_rxc = !rst_n || restart || ev_fire || rx_code;              // RX decoder
  wire en_buf = !rst_n || (HAS_PBUF && (restart || bmoved || bmoved2 || (exec && (op == OP_MEM)))); // packet buffer pointer
  wire gclk_ins, gclk_tmr, gclk_crc, gclk_txc, gclk_rxc, gclk_buf, gclk_pin;
  pemu_cg u_cg_ins (.clk(clk), .en(en_ins), .gclk(gclk_ins));
  pemu_cg u_cg_tmr (.clk(clk), .en(en_tmr), .gclk(gclk_tmr));
  pemu_cg u_cg_crc (.clk(clk), .en(en_crc), .gclk(gclk_crc));
  pemu_cg u_cg_txc (.clk(clk), .en(en_txc), .gclk(gclk_txc));
  pemu_cg u_cg_rxc (.clk(clk), .en(en_rxc), .gclk(gclk_rxc));
  pemu_cg u_cg_buf (.clk(clk), .en(en_buf), .gclk(gclk_buf));
  pemu_cg u_cg_pin (.clk(clk), .en(en_pin), .gclk(gclk_pin));

  // always clocked: single-bit flags
  always @(posedge clk) begin
    if (!rst_n || restart) begin
      jp_q   <= rst_n && jp;
      tmo_q  <= 1'b0;
      viol_q <= 1'b0;
      mbusy  <= 1'b0;
      mread  <= 1'b0;
    end else begin
      jp_q   <= jp;
      tmo_q  <= !mark && (y != 16'd0) && (timer >= y);        // MARK also drops a time-out that was due
      viol_q <= rx_sample && r_stuff && (rx_d == rlast) && !ev_fire;
      mbusy  <= own_acc;
      mread  <= own_acc && !arg[6];
    end
  end

  always @(posedge clk) begin
    if (!rst_n) begin
      ev_last   <= 1'b0;
      ev_arm    <= 1'b0;
      line_pend <= 1'b0;
      rx_lvl    <= 1'b0;
    end else if (restart) begin
      ev_last   <= pins_in[ev_pin];
      ev_arm    <= 1'b1;
      line_pend <= 1'b0;
      rx_lvl    <= rx_s;
    end else if (ev_fire) begin
      ev_last   <= pins_in[ev_pin];
`ifndef BUG_EVENT_NO_ONESHOT
      ev_arm    <= 1'b0;          // one-shot: the vector code re-arms with SET EVENT, 1
`endif
      line_pend <= 1'b0;
      rx_lvl    <= rx_s;
    end else begin
      ev_last   <= pins_in[ev_pin];
      rx_lvl    <= rx_s;
      line_pend <= do_ins && tx_raw;
      if (do_ins && tx_raw) ob_q <= out_base;
      if (do_ins && ev_arm_wr) ev_arm <= ev_arm_val;
    end
  end

  // instruction registers: change only on reset, restart, an event or a tick
  always @(posedge gclk_ins) if (`PEMU_CG_ON(en_ins)) begin
    if (!rst_n) begin
      pc          <= 8'd0;
      link        <= 8'd0;
      flag        <= 1'b0;
      xt          <= 2'd0;
      x           <= 16'd0;
      y           <= 16'd0;
      osr         <= 16'd0;
      osr_cnt     <= 5'd16;
      isr         <= 16'd0;
      isr_cnt     <= 5'd0;
      dly         <= 3'd0;
      last_pins   <= 16'd0;
      irq_waiting <= 1'b0;
      stall_q     <= 1'b0;
      pins_out_r  <= 16'd0;
      pins_dir_r  <= 16'd0;
    end else if (restart) begin
      pc          <= start_pc;
      link        <= 8'd0;
      flag        <= 1'b0;
      xt          <= 2'd0;
      x           <= 16'd0;
      y           <= 16'd0;
      osr         <= 16'd0;
      osr_cnt     <= 5'd16;
      isr         <= 16'd0;
      isr_cnt     <= 5'd0;
      dly         <= 3'd0;
      last_pins   <= pins_in;
      irq_waiting <= 1'b0;
      stall_q     <= 1'b0;
      pins_dir_r  <= rel_start ? 16'd0 : own;
    end else if (ev_fire) begin
      // pin-event vector: resynchronise to the vector, like a restart that keeps the data
      pc          <= ev_pc;
      if (!ev_keep) xt <= 2'd0;
      isr         <= 16'd0;
      isr_cnt     <= 5'd0;
      dly         <= 3'd0;
      irq_waiting <= 1'b0;
      stall_q     <= 1'b0;
      last_pins   <= pins_in;
    end else if (tick) begin
      last_pins <= pins_in;
      if (dly != 3'd0) begin
        dly <= dly - 3'd1;
`ifdef BUG_OWN_MEM_NO_WAIT
      end else begin
`else
      end else if (!mbusy) begin
`endif
`ifdef BUG_SIDE_ONLY_ON_DONE
        if (done) pins_out_r <= nx_pout;                               // planted bug: side-set lost while stalled
`else
        pins_out_r  <= nx_pout;
`endif
        irq_waiting <= nx_irq_waiting;
        stall_q     <= !done;
        pins_dir_r  <= nx_pdir;                // equals side_pdir while stalled: direction writes only come with done
        if (done) begin
          pc       <= nx_pc;
          link     <= nx_link;
          flag     <= nx_flag;
          xt       <= nx_xt;
          x        <= nx_x;
          y        <= nx_y;
          osr      <= nx_osr;
          osr_cnt  <= nx_osr_cnt;
          isr      <= nx_isr;
          isr_cnt  <= nx_isr_cnt;
`ifdef BUG_DELAY_EXTRA
          dly      <= (dly_field != 3'd0) ? dly_field + 3'd1 : 3'd0;  // planted bug: one tick too long
`else
          dly      <= dly_field;
`endif
        end
      end
    end
    // MEM READ OWN: the word arrives one clock after the instruction (nothing else writes the OSR then)
    if (rst_n && !restart && mread) begin
      osr     <= instr;
      osr_cnt <= 5'd0;
    end
  end

  // timer (counts clocks while enabled) and tick divider
  always @(posedge gclk_tmr) if (`PEMU_CG_ON(en_tmr)) begin
    if (!rst_n) begin
      timer   <= 16'd0;
      div_cnt <= 17'd0;
      fracc   <= 4'd0;
      stretch <= 1'b0;
    end else if (restart) begin
      timer   <= 16'd0;
      div_cnt <= div_n;         // = CLKDIV: first instruction runs on the next clock
      fracc   <= 4'd0;
      stretch <= 1'b0;
    end else if (ev_fire && !ev_keep) begin
      if ((timer != 16'hFFFF) && (tick || !tmr_tick)) timer <= timer + 16'd1;
      div_cnt <= div_n;         // CLKDIV (next clock), or mid-bit with clock recovery
    end else begin
      div_cnt <= div_n;
      stretch <= stretch_n;
      if (tick) fracc <= frac_sum[3:0];
      if (enable) begin
        if (mark)                   timer <= 16'd1;     // timer = clocks elapsed since MARK
        else if ((timer != 16'hFFFF) && (tick || !tmr_tick)) timer <= timer + 16'd1;
      end
    end
  end

  // CRC unit
  always @(posedge gclk_crc) if (`PEMU_CG_ON(en_crc)) begin
    if (!rst_n) begin
      crc     <= 32'd0;
      crc_buf <= 16'd0;
      crc_n   <= 5'd0;
    end else if (restart) begin
      crc_buf <= 16'd0;
      crc_n   <= 5'd0;
    end else if (ev_fire) begin
      if (crc_busy) begin
        crc     <= crc_step;
        crc_buf <= crc_buf >> 1;
        crc_n   <= crc_n - 5'd1;
      end
    end else begin
      if (crc_load) begin
        crc_buf <= crc_load_bits;
        crc_n   <= crc_load_n;
      end else if (crc_busy) begin
        crc     <= crc_step;
        crc_buf <= crc_buf >> 1;
        crc_n   <= crc_n - 5'd1;
      end
      if (tick && (dly == 3'd0) && done && !crc_load && !crc_busy) crc <= nx_crc;
    end
  end

  // TX line coder (serializer)
  always @(posedge gclk_txc) if (`PEMU_CG_ON(en_txc)) begin
    if (!rst_n) begin
      coder_own <= 1'b0;
      cbuf      <= 16'd0;
      ccnt      <= 5'd0;
      cur       <= 1'b0;
      mact      <= 1'b0;
      line      <= 1'b0;
      trun      <= 3'd0;
      tlast     <= 1'b0;
      coder_lvl <= 1'b0;
    end else if (restart) begin
      coder_own <= 1'b0;
      cbuf      <= 16'd0;
      ccnt      <= 5'd0;
      mact      <= 1'b0;
      cur       <= 1'b0;
      line      <= pins_out_r[out_base];
      coder_lvl <= pins_out_r[out_base];
      trun      <= 3'd0;
      tlast     <= 1'b0;
    end else if (ev_fire) begin
      cbuf      <= 16'd0;         // both line coders restart
      ccnt      <= 5'd0;
      mact      <= 1'b0;
      coder_own <= 1'b0;
      line      <= line_e;
      coder_lvl <= line_e;
      trun      <= 3'd0;
      tlast     <= 1'b0;
    end else begin
      if (do_ins && tx_raw) coder_own <= 1'b0;
      else if (tx_emit)     coder_own <= 1'b1;
      cbuf      <= cbuf_n;
      ccnt      <= ccnt_n;
      mact      <= mact_n;
      cur       <= cur_n;
      line      <= line_n;
      coder_lvl <= lvl_n;
      if (do_ins && tx_raw) begin
        trun  <= 3'd0;
        tlast <= 1'b0;
      end else if (tx_emit) begin
        trun  <= ((tx_bit == tlast) && (trun != 3'd0)) ? trun_inc : 3'd1;
        tlast <= tx_bit;
      end
    end
  end

  // RX line coder (deserializer)
  always @(posedge gclk_rxc) if (`PEMU_CG_ON(en_rxc)) begin
    if (!rst_n) begin
      rbuf  <= 16'd0;
      rcnt  <= 5'd0;
      rprev <= 1'b0;
      rrun  <= 3'd0;
      rlast <= 1'b0;
    end else if (restart) begin
      rbuf  <= 16'd0;
      rcnt  <= 5'd0;
      rprev <= rx_s;
      rrun  <= 3'd0;
      rlast <= 1'b0;
    end else if (ev_fire) begin
      rbuf  <= (manch_rx && rx_sample) ? {15'd0, rx_s} : 16'd0;   // Manchester: the edge is the first bit
      rcnt  <= (manch_rx && rx_sample) ? 5'd1 : 5'd0;
      rprev <= rx_lvl;        // level before the edge, for NRZI decoding of the first bit
      rrun  <= 3'd0;
      rlast <= 1'b0;
    end else begin
      rbuf <= r_app ? (r_base | ({15'd0, rx_d} << rc_base)) : r_base;
      // end of a Manchester frame: a word in progress (bits waiting, or bits already in the ISR) is
      // completed with zeros (the bits above rcnt are 0)
      rcnt <= r_app ? (rc_base + 5'd1) : ((rx_lost && ((rc_base != 5'd0) || (isr_cnt != 5'd0))) ? 5'd16 : rc_base);
      if (rx_sample) begin
        rprev <= rx_s;
        rlast <= rx_d;
        rrun  <= manch_rx ? 3'd0 : (((rx_d == rlast) && (rrun != 3'd0)) ? rrun_inc : 3'd1);
      end else if (manch_rx && rx_code && tick) begin
        rrun  <= rrun_inc;    // Manchester receive: a bit time without a mid-bit edge
      end
    end
  end

  // packet buffer pointer: clocked only around MEM instructions
  // output phase registers: clocked only with OUT_PHASE (see above)
  always @(posedge gclk_pin) if (`PEMU_CG_ON(en_pin)) begin
    if (!rst_n) begin
      po_q <= 16'd0;
      pd_q <= 16'd0;
    end else begin
      po_q <= pins_out_c;
      pd_q <= pins_dir_r;
    end
  end

  always @(posedge gclk_buf) if (`PEMU_CG_ON(en_buf)) begin
    if (!rst_n || restart) begin
      bptr    <= 8'd0;
      bmoved  <= 1'b1;
      bmoved2 <= 1'b1;
      buf_act <= 1'b0;
    end else begin
      bmoved2 <= bmoved;
      if (mem_ins && (arg[7:6] == 2'd2)) bptr <= {arg[8], arg[8], arg[5:0]};
      else if (mem_ins && arg[7] && arg[0]) bptr <= x[7:0];        // SEEK X
      else if (mem_ins && !arg[7])       bptr <= bptr + 8'd1;     // read and write step the pointer
      bmoved <= mem_ins && ((arg[7:6] != 2'd3) || arg[0]);
      if (HAS_PBUF && exec && (op == OP_MEM) && !arg[8]) buf_act <= 1'b1;                // asked for on the first try
    end
  end
`undef PEMU_CG_ON

endmodule
