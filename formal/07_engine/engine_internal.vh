// Inserted inside pemu_engine for formal (see ../common/inject.py).
`ifdef FORMAL
  reg f_init = 1, f_pv = 0;
  always @(posedge clk) begin f_init <= 0; f_pv <= rst_n; end
  always @(*) if (f_init) assume (!rst_n);
  reg p_ev_fire, p_restart, p_rearm, p_own_ok, p_mem_move, p_mem_try, p_rst;
  reg [15:0] p_own;
  reg [7:0]  p_bptr, p_link, p_ret;
  reg        p_oacc, p_call;
  reg        p_ev_arm, p_buf_act, p_mread;
  reg [15:0] p_instr;
  wire [15:0] pins_dir_exp = rel_start ? 16'd0 : own;          // restart: drive the owned pins, or release them
  wire [7:0] nx_pc_seq = (pc == wrap_top) ? wrap_bot : pc + 8'd1;
  always @(posedge clk) begin
    p_rst      <= rst_n;
    p_ev_fire  <= ev_fire;
    p_restart  <= restart;
    p_rearm    <= do_ins && ev_arm_wr && ev_arm_val;
    p_own      <= pins_dir_exp;
    p_mem_move <= mem_ins && ((arg[7:6] != 2'd3) || arg[0]);
    p_mem_try  <= exec && (op == OP_MEM) && !arg[8];
    p_oacc     <= own_acc;
    p_call     <= do_ins && (op == OP_FAR) && arg[8];
    p_ret      <= nx_pc_seq;
    p_link     <= link;
    p_instr    <= instr;
    p_mread    <= mread;
    p_bptr     <= bptr;
    p_ev_arm   <= ev_arm;
    p_buf_act  <= buf_act;
  end
  always @(posedge clk) if (!f_init && f_pv && rst_n) begin
    // pin-event vector: one-shot, re-armed only by a restart or SET EVENT, 1
    if (p_ev_fire && !p_restart) assert (!ev_arm);
    if (!p_ev_arm && ev_arm) assert (p_restart || p_rearm);
    // on restart the pin directions come from the ownership mask
    if (p_restart) assert (pins_dir_r == p_own);
    // packet buffer
    if (buf_we) assert (buf_ok);                                        // writes only into a lent memory
    if (mem_ins && !arg[8] && arg[7:6] == 2'd0) assert (buf_rvalid && !bmoved && !bmoved2);  // reads only settled data
    if (bptr != p_bptr) assert (p_mem_move || p_restart);              // the pointer moves only by MEM or restart
    if (p_mem_move && !p_restart) assert (bmoved);                      // and every move is flagged
    if (!p_buf_act && buf_act) assert (p_mem_try);                     // the buffer is asked for only by MEM
    // the engine's own memory as data
    if (own_we) assert (own_acc);
    if (own_acc) assert (enable && !restart && !ev_fire && fetch_pc == bptr);   // only by a running engine, at the pointer
    if (p_oacc && !p_restart) assert (mbusy && !exec && !own_acc);              // the word is never run as an instruction
    if (mbusy) assert (fetch_en);                                      // and the instruction is read again
    if (p_mread && !p_restart) assert (osr == p_instr && osr_cnt == 5'd0);       // a read reaches the OSR
    // call and return
    if (link != p_link) assert (p_call || p_restart);                  // only CALL writes the return address
    if (p_call && !p_restart) assert (link == p_ret);
    if (do_ins && op == OP_JX && arg[8:6] == 3'd0) assert (nx_pc == link);
    // a time-out event comes only after the timer had reached Y, and Y is not 0
    if (ev_fire && ev_src == 2'd1) assert (tmo_q);
    // reachability
    cover (own_acc && own_we);
    cover (p_mread);
    cover (do_ins && op == OP_JX && arg[8:6] == 3'd0 && link != 8'd0);
    cover (ev_fire && ev_src == 2'd1);
    cover (ev_fire && ev_src == 2'd2);
    cover (ev_fire);
    cover (buf_we);
    cover (mem_ins && !arg[8] && arg[7:6] == 2'd0);
    cover (p_ev_fire && ev_arm);                                        // re-armed after firing
  end
  // every opcode completes (0..14: JMP WAIT IN OUT PUSH/PULL MOV IRQ SET LDI MARK NOP MEM FAR ALU JX)
  genvar fo;
  generate
    for (fo = 0; fo < 15; fo = fo + 1) begin : f_op
      always @(posedge clk) if (!f_init && f_pv && rst_n) cover (do_ins && op == fo);
    end
  endgenerate
`endif
