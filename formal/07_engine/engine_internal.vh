// Inserted inside pemu_engine for formal (see ../common/inject.py).
`ifdef FORMAL
  reg f_init = 1, f_pv = 0;
  always @(posedge clk) begin f_init <= 0; f_pv <= rst_n; end
  always @(*) if (f_init) assume (!rst_n);
  reg p_ev_fire, p_restart, p_rearm, p_own_ok, p_mem_move, p_mem_try, p_rst;
  reg [15:0] p_own;
  reg [5:0]  p_bptr;
  reg        p_ev_arm, p_buf_act;
  always @(posedge clk) begin
    p_rst      <= rst_n;
    p_ev_fire  <= ev_fire;
    p_restart  <= restart;
    p_rearm    <= do_ins && ev_arm_wr && ev_arm_val;
    p_own      <= own;
    p_mem_move <= mem_ins && (arg[7:6] != 2'd3);
    p_mem_try  <= exec && (op == OP_MEM);
    p_bptr     <= bptr;
    p_ev_arm   <= ev_arm;
    p_buf_act  <= buf_act;
  end
  always @(posedge clk) if (!f_init && f_pv && rst_n) begin
    // pin-event vector: one-shot, re-armed only by a restart or SET EVENT, 1
    if (p_ev_fire && !p_restart) assert (!ev_arm);
    if (!p_ev_arm && ev_arm) assert (p_restart || p_rearm);
    // on restart the pin directions come from the ownership mask
    if (p_restart) assert (pins_dir == p_own);
    // packet buffer
    if (buf_we) assert (buf_ok);                                        // writes only into a lent memory
    if (mem_ins && arg[7:6] == 2'd0) assert (buf_rvalid && !bmoved && !bmoved2);  // reads only settled data
    if (bptr != p_bptr) assert (p_mem_move || p_restart);              // the pointer moves only by MEM or restart
    if (p_mem_move && !p_restart) assert (bmoved);                      // and every move is flagged
    if (!p_buf_act && buf_act) assert (p_mem_try);                     // the buffer is asked for only by MEM
    // reachability
    cover (ev_fire);
    cover (buf_we);
    cover (mem_ins && arg[7:6] == 2'd0);
    cover (p_ev_fire && ev_arm);                                        // re-armed after firing
  end
  // every opcode completes (0..11: JMP WAIT IN OUT PUSH/PULL MOV IRQ SET LDI MARK NOP MEM)
  genvar fo;
  generate
    for (fo = 0; fo < 12; fo = fo + 1) begin : f_op
      always @(posedge clk) if (!f_init && f_pv && rst_n) cover (do_ins && op == fo);
    end
  endgenerate
`endif
