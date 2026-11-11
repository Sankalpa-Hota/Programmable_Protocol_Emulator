/*
 * Copyright (c) 2026 The PEMU team
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

// One PEMU protocol engine. See docs/architecture.md for the instruction set.
// Executes one instruction per tick (tick = every clkdiv+1 clocks).
module pemu_engine (
    input  wire        clk,
    input  wire        rst_n,

    // control from the host
    input  wire        enable,
    input  wire        restart,
    input  wire        fifo_clear,

    // configuration
    input  wire [15:0] clkdiv,
    input  wire [5:0]  wrap_top,
    input  wire [5:0]  wrap_bot,
    input  wire [5:0]  start_pc,
    input  wire [3:0]  out_base,
    input  wire [4:0]  out_count,
    input  wire [3:0]  set_base,
    input  wire [2:0]  set_count,
    input  wire [3:0]  side_base,
    input  wire [1:0]  side_count,
    input  wire        side_dir,     // 1: side-set drives pin directions (open-drain clocks)
    input  wire [3:0]  in_base,
    input  wire [3:0]  jmp_pin,
    input  wire [13:0] shiftcfg,
    input  wire [31:0] poly,
    input  wire [15:0] own,          // owned pins: they become outputs on restart

    // program memory (synchronous read: instr is the word at the fetch_pc of the previous clock)
    output wire [5:0]  fetch_pc,
    input  wire [15:0] instr,
    output wire [5:0]  dbg_pc,

    // pins
    input  wire [15:0] pins_in,
    output reg  [15:0] pins_out,
    output reg  [15:0] pins_dir,

    // shared IRQ flags
    input  wire [7:0]  irq_in,
    output reg  [7:0]  irq_set,
    output reg  [7:0]  irq_clr,

    // host side of the FIFOs
    input  wire        tx_push,
    input  wire [15:0] tx_wdata,
    output wire        tx_full,
    input  wire        rx_pop,
    output wire [15:0] rx_rdata,
    output wire        rx_empty,

    // debug / status
    output wire [15:0] dbg_x,
    output wire [15:0] dbg_y,
    output wire [31:0] dbg_crc,
    output wire        stalled,
    output wire        dly_pending
);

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

  wire       out_right  = shiftcfg[0];
  wire       in_right   = shiftcfg[1];
  wire       autopull   = shiftcfg[2];
  wire       autopush   = shiftcfg[3];
  wire [4:0] pull_th    = (shiftcfg[7:4] == 4'd0) ? 5'd16 : {1'b0, shiftcfg[7:4]};
  wire [4:0] push_th    = (shiftcfg[11:8] == 4'd0) ? 5'd16 : {1'b0, shiftcfg[11:8]};
  wire       crc_on_out = shiftcfg[12];
  wire       crc_on_in  = shiftcfg[13];

  wire [3:0] op   = instr[15:12];
  wire [2:0] ds   = instr[11:9];
  wire [8:0] arg  = instr[8:0];
  wire [4:0] nbit = {1'b0, arg[3:0]} + 5'd1;   // 1..16 for IN / OUT

  // ------------------------------------------------------------------
  // state
  // ------------------------------------------------------------------
  reg [5:0]  pc;
  reg [15:0] x;
  reg [15:0] y;
  reg [15:0] osr;
  reg [4:0]  osr_cnt;
  reg [15:0] isr;
  reg [4:0]  isr_cnt;
  reg [2:0]  dly;
  reg [15:0] div_cnt;
  reg [15:0] timer;
  reg [31:0] crc;
  reg [15:0] crc_buf;
  reg [4:0]  crc_n;
  reg [15:0] last_pins;
  reg        irq_waiting;
  reg        stall_q;

  assign dbg_pc      = pc;
  assign dbg_x       = x;
  assign dbg_y       = y;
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

  pemu_fifo u_txf (
      .clk(clk), .rst_n(rst_n), .clear(fifo_clear),
      .push(tx_push), .din(tx_wdata),
      .pop(tx_pop_eng), .dout(tx_head),
      .full(tx_full), .empty(tx_empty)
  );

  pemu_fifo u_rxf (
      .clk(clk), .rst_n(rst_n), .clear(fifo_clear),
      .push(rx_push_eng), .din(rx_wdata_eng),
      .pop(rx_pop), .dout(rx_rdata),
      .full(rx_full), .empty(rx_empty)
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

  function [15:0] lowmask;
    input [4:0] n;
    begin
      lowmask = (n >= 5'd16) ? 16'hFFFF : ((16'd1 << n) - 16'd1);
    end
  endfunction

  function [15:0] rotl16;
    input [15:0] v;
    input [3:0]  s;
    begin
      rotl16 = (v << s) | (v >> (5'd16 - {1'b0, s}));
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
  wire tick = enable && (div_cnt == clkdiv);
  wire exec = tick && (dly == 3'd0) && !restart;

  // side-set and delay split of the DS field
  wire [2:0] side_val  = ds >> (3 - side_count);
  wire [2:0] dly_mask  = 3'b111 >> side_count;
  wire [2:0] dly_field = ds & dly_mask;

  // ------------------------------------------------------------------
  // CRC step (1 bit per clock, reflected form)
  // ------------------------------------------------------------------
  // CRC width follows the polynomial: in reflected form the top set bit of POLY is
  // bit (width - 1), so smearing it to the right gives the mask of used CRC bits.
  wire [31:0] crc_mask = poly | (poly >> 1) | (poly >> 2) | (poly >> 3) | (poly >> 4) | (poly >> 5)
                       | (poly >> 6) | (poly >> 7) | (poly >> 8) | (poly >> 9) | (poly >> 10) | (poly >> 11)
                       | (poly >> 12) | (poly >> 13) | (poly >> 14) | (poly >> 15) | (poly >> 16)
                       | (poly >> 17) | (poly >> 18) | (poly >> 19) | (poly >> 20) | (poly >> 21)
                       | (poly >> 22) | (poly >> 23) | (poly >> 24) | (poly >> 25) | (poly >> 26)
                       | (poly >> 27) | (poly >> 28) | (poly >> 29) | (poly >> 30) | (poly >> 31);
  wire [31:0] crc_step = ((crc >> 1) ^ (((crc[0] ^ crc_buf[0]) != 1'b0) ? poly : 32'd0)) & crc_mask;

  // ------------------------------------------------------------------
  // execute (combinational)
  // ------------------------------------------------------------------
  reg        done;
  reg [5:0]  nx_pc;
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
  reg        pw_en;
  reg        pw_dir;
  reg [15:0] pw_val;
  reg [3:0]  pw_base;
  reg [4:0]  pw_n;

  always @* begin
    done           = 1'b0;
`ifdef BUG_WRAP_IGNORED
    nx_pc          = pc + 6'd1;                                          // planted bug: no wrap
`else
    nx_pc          = (pc == wrap_top) ? wrap_bot : pc + 6'd1;
`endif
    nx_x           = x;
    nx_y           = y;
    nx_osr         = osr;
    nx_osr_cnt     = osr_cnt;
    nx_isr         = isr;
    nx_isr_cnt     = isr_cnt;
    nx_pout        = pins_out;
    nx_pdir        = pins_dir;
    side_pdir      = pins_dir;
    nx_crc         = crc;
    crc_load       = 1'b0;
    crc_load_bits  = 16'd0;
    crc_load_n     = 5'd0;
    mark           = 1'b0;
    nx_irq_waiting = irq_waiting;
    side_res       = 16'd0;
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
    case ((op == OP_MOV) ? arg[2:0] : arg[8:6])
      3'd0: src_v = pins_rot;
      3'd1: src_v = x;
      3'd2: src_v = y;
      3'd3: src_v = 16'd0;
      3'd4: src_v = timer;
      3'd5: src_v = crc[15:0];
      3'd6: src_v = isr;
      3'd7: src_v = osr;
    endcase

    if (exec) begin
      // side-set is applied every time the instruction is tried
      side_res = put_bits(side_dir ? pins_dir : pins_out, {13'd0, side_val}, side_base, {3'd0, side_count});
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
          if (cond) nx_pc = arg[5:0];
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
          val = src_v & lowmask(nbit);
          if (in_right) isr_s = (isr >> nbit) | (val << (5'd16 - nbit));
          else          isr_s = (isr << nbit) | val;
          cnt_sum = (({1'b0, isr_cnt} + {1'b0, nbit}) > 6'd16) ? 5'd16 : isr_cnt + nbit;
          need_crc = crc_on_in || (arg[8:6] == 3'd5);
          if (need_crc && crc_busy) begin
            done = 1'b0;
`ifndef BUG_AUTOPUSH_NO_STALL
          end else if (autopush && (cnt_sum >= push_th) && rx_full) begin
            done = 1'b0;
`endif
          end else begin
            done = 1'b1;
            if (crc_on_in) begin
              crc_load      = 1'b1;
              crc_load_bits = val;
              crc_load_n    = nbit;
            end
            if (autopush && (cnt_sum >= push_th)) begin
              rx_push_eng  = 1'b1;
              rx_wdata_eng = in_right ? (isr_s >> (5'd16 - cnt_sum)) : isr_s;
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
          if (autopull && (osr_cnt >= pull_th)) begin
            osr_s = pull_word;
            cnt_s = 5'd0;
          end
          if (out_right) begin
            val   = osr_s & lowmask(nbit);
            osr_s = osr_s >> nbit;
          end else begin
            val   = osr_s >> (5'd16 - nbit);
            osr_s = osr_s << nbit;
          end
          cnt_sum  = (({1'b0, cnt_s} + {1'b0, nbit}) > 6'd16) ? 5'd16 : cnt_s + nbit;
          need_crc = crc_on_out || (arg[8:6] == 3'd7);
          if (autopull && (osr_cnt >= pull_th) && tx_empty) begin
            done = 1'b0;
          end else if (need_crc && crc_busy) begin
            done = 1'b0;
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
              crc_load_bits = out_right ? val : (rev16(val) >> (5'd16 - nbit));
`endif
              crc_load_n    = nbit;
            end
            case (arg[8:6])
              3'd0: begin pw_en = 1'b1; pw_val = val; pw_base = out_base; pw_n = nbit; end
              3'd1: nx_x = val;
              3'd2: nx_y = val;
              3'd4: begin pw_en = 1'b1; pw_dir = 1'b1; pw_val = val; pw_base = out_base; pw_n = nbit; end
              3'd5: nx_pc = val[5:0];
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
              rx_wdata_eng = (in_right && isr_cnt != 5'd0) ? (isr >> (5'd16 - isr_cnt)) : isr;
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
                nx_osr     = x;
                nx_osr_cnt = 5'd0;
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
            2'd2:    val = rev16(src_v);
            default: val = src_v;
          endcase
          mov_dst  = arg[8:6];
          need_crc = (arg[2:0] == 3'd5) || (mov_dst == 3'd3);
          if (need_crc && crc_busy) begin
            done = 1'b0;
          end else begin
            done = 1'b1;
            case (mov_dst)
              3'd0: begin pw_en = 1'b1; pw_val = val; pw_base = out_base; pw_n = out_count; end
              3'd1: nx_x = val;
              3'd2: nx_y = val;
              3'd3: nx_crc = {((arg[5:4] == 2'd1) ? 16'hFFFF : 16'h0000), val} & crc_mask;
              3'd4: begin pw_en = 1'b1; pw_dir = 1'b1; pw_val = val; pw_base = out_base; pw_n = out_count; end
              3'd5: nx_pc = val[5:0];
              3'd6: begin nx_isr = val; nx_isr_cnt = 5'd0; end
              3'd7: begin nx_osr = val; nx_osr_cnt = 5'd0; end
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
          done = 1'b1;
          case (arg[8:6])
            3'd0: begin pw_en = 1'b1; pw_val = {10'd0, arg[5:0]}; pw_base = set_base; pw_n = {2'd0, set_count}; end
            3'd1: nx_x = {10'd0, arg[5:0]};
            3'd2: nx_y = {10'd0, arg[5:0]};
            3'd4: begin pw_en = 1'b1; pw_dir = 1'b1; pw_val = {10'd0, arg[5:0]}; pw_base = set_base; pw_n = {2'd0, set_count}; end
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

        default: done = 1'b1;   // reserved opcodes act as NOP
      endcase

      // the single shared pin-write unit (instruction writes win over side-set)
      if (pw_en) begin
        if (pw_dir) nx_pdir = put_bits(nx_pdir, pw_val, pw_base, pw_n);
        else        nx_pout = put_bits(nx_pout, pw_val, pw_base, pw_n);
      end
    end
  end

  // Address for the synchronous program memory: the PC this engine will have after the
  // coming clock edge, so the memory output always holds the instruction at PC.
  assign fetch_pc = restart ? start_pc : ((exec && done) ? nx_pc : pc);

  // ------------------------------------------------------------------
  // registers
  // ------------------------------------------------------------------
  always @(posedge clk) begin
    if (!rst_n) begin
      pc          <= 6'd0;
      x           <= 16'd0;
      y           <= 16'd0;
      osr         <= 16'd0;
      osr_cnt     <= 5'd16;
      isr         <= 16'd0;
      isr_cnt     <= 5'd0;
      dly         <= 3'd0;
      div_cnt     <= 16'd0;
      timer       <= 16'd0;
      crc         <= 32'd0;
      crc_buf     <= 16'd0;
      crc_n       <= 5'd0;
      last_pins   <= 16'd0;
      irq_waiting <= 1'b0;
      stall_q     <= 1'b0;
      pins_out    <= 16'd0;
      pins_dir    <= 16'd0;
    end else if (restart) begin
      pc          <= start_pc;
      x           <= 16'd0;
      y           <= 16'd0;
      osr         <= 16'd0;
      osr_cnt     <= 5'd16;
      isr         <= 16'd0;
      isr_cnt     <= 5'd0;
      dly         <= 3'd0;
      div_cnt     <= clkdiv;        // first instruction runs on the next clock after a restart
      timer       <= 16'd0;
      crc_buf     <= 16'd0;
      crc_n       <= 5'd0;
      last_pins   <= pins_in;
      irq_waiting <= 1'b0;
      stall_q     <= 1'b0;
      pins_dir    <= own;
    end else begin
      // timer counts system clocks while enabled
      if (enable) begin
        if (mark)                timer <= 16'd1;     // timer = clocks elapsed since MARK
        else if (timer != 16'hFFFF) timer <= timer + 16'd1;
      end

      // clock divider
      if (enable) begin
        if (div_cnt == clkdiv) div_cnt <= 16'd0;
        else                   div_cnt <= div_cnt + 16'd1;
      end

      // CRC unit
      if (crc_load) begin
        crc_buf <= crc_load_bits;
        crc_n   <= crc_load_n;
      end else if (crc_busy) begin
        crc     <= crc_step;
        crc_buf <= crc_buf >> 1;
        crc_n   <= crc_n - 5'd1;
      end

      if (tick) begin
        last_pins <= pins_in;
        if (dly != 3'd0) begin
          dly <= dly - 3'd1;
        end else begin
`ifdef BUG_SIDE_ONLY_ON_DONE
          if (done) pins_out <= nx_pout;                                 // planted bug: side-set lost while stalled
`else
          pins_out    <= nx_pout;
`endif
          irq_waiting <= nx_irq_waiting;
          stall_q     <= !done;
          if (!done) pins_dir <= side_pdir;          // side-set directions apply while stalled too
          if (done) begin
            pc       <= nx_pc;
            x        <= nx_x;
            y        <= nx_y;
            osr      <= nx_osr;
            osr_cnt  <= nx_osr_cnt;
            isr      <= nx_isr;
            isr_cnt  <= nx_isr_cnt;
            pins_dir <= nx_pdir;
            if (!crc_load && !crc_busy) crc <= nx_crc;
`ifdef BUG_DELAY_EXTRA
            dly      <= (dly_field != 3'd0) ? dly_field + 3'd1 : 3'd0;  // planted bug: one tick too long
`else
            dly      <= dly_field;
`endif
          end
        end
      end
    end
  end

endmodule
