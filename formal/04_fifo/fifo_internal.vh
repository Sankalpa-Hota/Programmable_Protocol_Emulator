// Inserted inside pemu_fifo for formal (see ../common/inject.py). Uses the FIFO's own state.
// Data order: the solver picks one push (f_track, any time) and the value is free; that word is followed
// until it leaves. Invariants that make the proof inductive: it sits in storage slot rd_ptr + f_ahead,
// and fewer than count words are in front of it.
`ifdef FORMAL
  reg f_init = 1;
  always @(posedge clk) f_init <= 0;
  (* anyseq *) wire f_track;
  reg        f_in;
  reg [1:0]  f_ahead;
  reg [15:0] f_val;
  wire [15:0] f_slot = ((rd_ptr + f_ahead) == 2'd0) ? word0 : ((rd_ptr + f_ahead) == 2'd1) ? word1 :
                       ((rd_ptr + f_ahead) == 2'd2) ? word2 : word3;
  always @(posedge clk) begin
    if (!rst_n || clear) begin
      f_in <= 0; f_ahead <= 0;
    end else begin
      if (f_in && do_pop) begin
        if (f_ahead == 0) f_in <= 0; else f_ahead <= f_ahead - 2'd1;
      end
      if (f_track && do_push && !f_in) begin
        f_in <= 1; f_val <= din;
        f_ahead <= count[1:0] - (do_pop ? 2'd1 : 2'd0);
      end
    end
  end
  always @(*) if (f_init) assume (!rst_n);
  always @(posedge clk) if (!f_init && $past(rst_n) && rst_n) begin
    assert (count <= 3'd4);                                    // no overflow
    assert (!(full && empty));
    assert (wr_ptr == ((rd_ptr + count[1:0]) & 2'd3));         // pointers agree with the count
    if (f_in) assert ({1'b0, f_ahead} < count);               // the tracked word is inside
    if (f_in) assert (f_slot == f_val);                       // and still holds its value
    if (f_in && f_ahead == 0) assert (dout == f_val);         // order: it is at the head when its turn comes
    cover (full);
    cover (f_in && f_ahead == 2'd3);                           // a tracked word with three in front
    cover (push && do_pop && full);                         // a push offered while full (dropped) with a pop
  end
`endif
