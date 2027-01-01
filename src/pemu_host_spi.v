/*
 * Copyright (c) 2026 The PEMU team
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

// SPI target (mode 0, MSB first) used by the host to load programs, write
// registers and move FIFO data. Inputs must already be synchronized.
// SCK must be at most clk / 8.
//
// Commands (byte 0, low nibble = argument):
//   0x1_ WRITE_REG  addr, {hi, lo}...       0x2_ READ_REG  addr, {hi, lo}...
//   0x3e PUSH       {hi, lo}... to engine e 0x4e POP       {hi, lo}... from engine e
//   0x5_ WRITE_IMEM addr, {hi, lo}...       0x6_ READ_IMEM addr, {hi, lo}...
module pemu_host_spi (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sck,
    input  wire        csn,
    input  wire        mosi,
    output wire        miso,

    // register bus
    output wire        reg_we,
    output wire [7:0]  reg_addr,
    output wire [15:0] reg_wdata,
    input  wire [15:0] reg_rdata,

    // program memory
    output wire        imem_we,
    output wire [9:0]  imem_addr,      // [9:8] engine, [7:6] page, [5:0] word
    output wire        imem_re,        // read request; data arrives on imem_rdata one clock later
    output wire [15:0] imem_wdata,
    input  wire [15:0] imem_rdata,

    // FIFOs
    output wire [3:0]  tx_push,
    output wire [15:0] tx_wdata,
    input  wire [3:0]  tx_full,
    output wire [3:0]  rx_pop,
    input  wire [63:0] rx_rdata,
    input  wire [3:0]  rx_empty,

    output reg         err_set
);

  localparam C_WREG = 4'h1;
  localparam C_RREG = 4'h2;
  localparam C_PUSH = 4'h3;
  localparam C_POP  = 4'h4;
  localparam C_WMEM = 4'h5;
  localparam C_RMEM = 4'h6;

  reg       sck_q;
  reg [2:0] bitcnt;
  reg [6:0] shin;
  reg [1:0] st;          // 0: command byte, 1: first byte after it, 2: data bytes
  reg       ph;          // which half of a 16-bit word comes next
  reg [7:0] cmd;
  reg [7:0] addr;        // register address; for program memory {engine[1:0], word[5:0]}
  reg [1:0] page;        // program memory: 64-word page, from bits 1:0 of the command
  reg [7:0] hold;
  reg [7:0] out_sh;
  reg       ld;          // load the next 16-bit read word in this cycle
  reg       ld2;         // program memory reads: the synchronous memory answers one clock later
  reg       pend_pop;    // a POP word is loaded but not yet consumed by the host
  reg       pend_empty;  // ... and the FIFO was empty when it was loaded

  wire active = !csn;
  wire rise   = active && sck && !sck_q;
  wire fall   = active && !sck && sck_q;
  wire bc     = rise && (bitcnt == 3'd7);     // byte complete
  wire [7:0] b = {shin, mosi};

  wire [3:0] c   = cmd[7:4];
  wire [1:0] eng = cmd[1:0];
  wire       _unused = &{cmd[3:2], 1'b0};

  assign miso       = active ? out_sh[7] : 1'b0;
  assign reg_addr   = addr;
  assign reg_wdata  = {hold, b};
  assign imem_addr  = {addr[7:6], page, addr[5:0]};
  // the next address of a burst: program memory carries from the word into the page, then the engine
  wire       is_mem = (c == C_WMEM) || (c == C_RMEM);
  wire [9:0] imem_next = imem_addr + 10'd1;
  assign imem_wdata = {hold, b};
  assign tx_wdata   = {hold, b};

  // word to send for read commands
  reg [15:0] rd_word;
  reg        rd_empty;
  always @* begin
    rd_word  = 16'd0;
    rd_empty = 1'b0;
    case (c)
      C_RREG: rd_word = reg_rdata;
      C_POP: begin
        rd_empty = rx_empty[eng];
        rd_word  = rd_empty ? 16'd0 : rx_rdata[eng*16 +: 16];
      end
      default: rd_word = 16'd0;
    endcase
  end

  // write strobes are combinational: they fire on the clock that completes
  // the low byte of a word, while {hold, b} and addr are still valid
  wire wr_word = bc && (st == 2'd2) && ph;
  assign reg_we  = wr_word && (c == C_WREG);
  assign imem_re = ld && (c == C_RMEM);
  assign imem_we = wr_word && (c == C_WMEM);
  assign tx_push = (wr_word && (c == C_PUSH) && !tx_full[eng]) ? (4'd1 << eng) : 4'd0;
  // POP words are only peeked when loaded; the FIFO entry is consumed when the host
  // clocks the first bit of that word (first SCK rise of the byte). A frame that ends
  // early therefore never loses a word.
  wire commit = rise && (bitcnt == 3'd0) && pend_pop;
`ifdef BUG_SPI_POP_ON_LOAD
  assign rx_pop  = (ld && (c == C_POP) && !rd_empty) ? (4'd1 << eng) : 4'd0;   // planted bug: the old prefetch-pop
`else
  assign rx_pop  = (commit && !pend_empty) ? (4'd1 << eng) : 4'd0;
`endif

  always @(posedge clk) begin
    err_set <= 1'b0;
    if (!rst_n) begin
      sck_q  <= 1'b0;
      bitcnt <= 3'd0;
      shin   <= 7'd0;
      st     <= 2'd0;
      ph     <= 1'b0;
      cmd    <= 8'd0;
      addr   <= 8'd0;
      page   <= 2'd0;
      hold   <= 8'd0;
      out_sh <= 8'd0;
      ld     <= 1'b0;
      ld2    <= 1'b0;
      pend_pop   <= 1'b0;
      pend_empty <= 1'b0;
    end else begin
      sck_q <= sck;
      ld    <= 1'b0;
      ld2   <= ld && (c == C_RMEM);
      if (!active) begin
`ifndef BUG_SPI_CS_NORESET
        bitcnt <= 3'd0;
`endif
        st     <= 2'd0;
        ph     <= 1'b0;
        out_sh <= 8'd0;
        pend_pop <= 1'b0;
      end else begin
        if (ld2) begin
          out_sh <= imem_rdata[15:8];
          hold   <= imem_rdata[7:0];
        end
        if (ld && (c != C_RMEM)) begin
          out_sh <= rd_word[15:8];
          hold   <= rd_word[7:0];
          if (c == C_POP) begin
            pend_pop   <= 1'b1;
            pend_empty <= rd_empty;
          end
        end
        if (commit) begin
          pend_pop <= 1'b0;
          if (pend_empty) err_set <= 1'b1;
        end

`ifdef BUG_SPI_SHIFT_EVERY_FALL
        if (fall) begin                                       // planted bug: also shifts after the last bit
`else
        if (fall && bitcnt != 3'd0) begin
`endif
          out_sh <= {out_sh[6:0], 1'b0};
        end

        if (rise) begin
          shin   <= {shin[5:0], mosi};
          bitcnt <= bitcnt + 3'd1;
        end

        if (bc) begin
          case (st)
            2'd0: begin
              cmd    <= b;
              page   <= b[1:0];
              st     <= 2'd1;
              ph     <= 1'b0;
              out_sh <= 8'd0;
              if (b[7:4] == C_POP) ld <= 1'b1;
            end
            2'd1: begin
              st <= 2'd2;
              case (c)
                C_WREG, C_WMEM: begin addr <= b; ph <= 1'b0; end
                C_RREG, C_RMEM: begin addr <= b; ph <= 1'b0; ld <= 1'b1; end
                C_PUSH:         begin hold <= b; ph <= 1'b1; end
                C_POP:          begin out_sh <= hold; ph <= 1'b1; end
                default: ;
              endcase
            end
            default: begin
              case (c)
                C_WREG, C_WMEM: begin
                  if (!ph) begin
                    hold <= b;
                    ph   <= 1'b1;
                  end else begin
`ifndef BUG_SPI_NO_AUTOINC
                    addr <= is_mem ? {imem_next[9:8], imem_next[5:0]} : addr + 8'd1;
                    page <= imem_next[7:6];
`endif
                    ph   <= 1'b0;
                  end
                end
                C_RREG, C_RMEM: begin
                  if (!ph) begin
                    out_sh <= hold;
                    ph     <= 1'b1;
                  end else begin
                    addr <= is_mem ? {imem_next[9:8], imem_next[5:0]} : addr + 8'd1;
                    page <= imem_next[7:6];
                    ld   <= 1'b1;
                    ph   <= 1'b0;
                  end
                end
                C_PUSH: begin
                  if (!ph) begin
                    hold <= b;
                    ph   <= 1'b1;
                  end else begin
                    if (tx_full[eng]) err_set <= 1'b1;
                    ph <= 1'b0;
                  end
                end
                C_POP: begin
                  if (!ph) begin
                    out_sh <= hold;
                    ph     <= 1'b1;
                  end else begin
                    ld <= 1'b1;
                    ph <= 1'b0;
                  end
                end
                default: ;
              endcase
            end
          endcase
        end
      end
    end
  end

endmodule
