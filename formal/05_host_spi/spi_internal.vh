// Inserted inside pemu_host_spi for formal (see ../common/inject.py).
// f_lo counts SCK rising edges since chip select fell (saturating at 32), f_m the same count modulo 16:
// an independent count of the frame position, checked against every write strobe.
`ifdef FORMAL
  reg f_init = 1;
  always @(posedge clk) f_init <= 0;
  always @(*) if (f_init) assume (!rst_n);
  reg [5:0] f_lo;
  reg [3:0] f_m;
  always @(posedge clk) begin
    if (!rst_n || !active) begin
      f_lo <= 0; f_m <= 0;
    end else if (rise) begin
      f_lo <= (f_lo == 6'd32) ? 6'd32 : f_lo + 6'd1;
      f_m  <= f_m + 4'd1;
    end
  end
  wire [5:0] f_lo1 = (f_lo == 6'd32) ? 6'd32 : f_lo + 6'd1;   // count including the edge of this clock
  wire [3:0] f_m1  = f_m + 4'd1;
  reg f_pv = 0;
  reg p_act, p_wpush_full, p_commit_empty, p_wmem;
  reg [9:0] p_maddr;
  always @(posedge clk) begin
    f_pv <= rst_n;
    p_act <= active;
    p_wmem  <= imem_we && active;
    p_maddr <= imem_addr;
    p_wpush_full   <= bc && (st == 2'd2) && ph && (c == C_PUSH) && tx_full[eng];
    p_commit_empty <= commit && pend_empty;
  end
  always @(posedge clk) if (!f_init && rst_n) begin
    // writes only on a complete 16-bit word after command and address
    if (reg_we || imem_we) assert (f_lo1 >= 6'd32 && f_m1 == 4'd0);
    // a memory burst goes to the next of the 1,024 words, across pages and engines
    if (f_pv && p_wmem && p_act && active) assert (imem_addr == p_maddr + 10'd1);
    // pushes only on a complete word after the command byte
    if (|tx_push) assert (f_lo1 >= 6'd24 && f_m1 == 4'd8);
    // nothing happens while chip select is high
    if (!active) assert (!reg_we && !imem_we && tx_push == 4'd0 && rx_pop == 4'd0);
    // the error pulse only after a push into a full FIFO or a committed pop of an empty one
    if (f_pv && err_set) assert (p_wpush_full || p_commit_empty);
    // an abort (chip select high) brings the interface back to idle one clock later
    if (f_pv && !p_act) assert (st == 2'd0 && !ph && bitcnt == 3'd0 && !pend_pop);
    // invariants linking the shadow count to the interface state (needed for induction)
    if (active) assert (bitcnt == f_m[2:0]);
    if (active) assert ((st == 2'd0) == (f_lo < 6'd8));
    if (active) assert ((st == 2'd1) == (f_lo >= 6'd8 && f_lo < 6'd16));
    if (active) assert ((st == 2'd2) == (f_lo >= 6'd16));
    assert (f_lo <= 6'd32);                                   // the shadow count saturates at 32
    if (f_lo < 6'd32) assert (f_m == f_lo[3:0]);
    // which half of a 16-bit word comes next follows the frame position: commands with an address byte
    // (register and memory reads and writes) start their words at bit 16, PUSH and POP at bit 8
    if (active && st != 2'd2) assert (!ph);
    if (active && st == 2'd2 && (c == C_WREG || c == C_WMEM || c == C_RREG || c == C_RMEM)) assert (ph == f_m[3]);
    if (active && st == 2'd2 && (c == C_PUSH || c == C_POP)) assert (ph == !f_m[3]);
    if (active && st == 2'd2 && !(c == C_WREG || c == C_WMEM || c == C_RREG || c == C_RMEM || c == C_PUSH || c == C_POP)) assert (!ph);
    if (pend_pop) assert (c == C_POP && st != 2'd0);           // a waiting POP word belongs to this frame's POP
    // reachability
    cover (reg_we);
    cover (imem_we);
    cover (|tx_push);
    cover (|rx_pop);
    cover (err_set);
    cover (imem_re);
    cover (active && st == 2'd2 && c == C_RREG);
    cover (active && st == 2'd2 && c == C_POP);
  end
`endif
