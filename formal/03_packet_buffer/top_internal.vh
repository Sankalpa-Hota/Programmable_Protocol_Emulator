// Inserted inside tt_um_pemu_protocol_emulator for formal (see ../common/inject.py).
// Engine slices and the host interface are free stubs (stubs.v): these hold for any engine and host behaviour.
`ifdef FORMAL
  reg f_init = 1;
  always @(posedge clk) f_init <= 0;
  always @(*) if (f_init) assume (!rst_n);
  // the write enable of memory g, as connected to the memory instances below
  wire [3:0] f_wen = {(host_here[3] && imem_we) || (lend[3] && e_bwe[2]),
                      (host_here[2] && imem_we) || (lend[2] && e_bwe[3]),
                      (host_here[1] && imem_we) || (lend[1] && e_bwe[0]),
                      (host_here[0] && imem_we) || (lend[0] && e_bwe[1])};
  genvar fg;
  generate
    for (fg = 0; fg < 4; fg = fg + 1) begin : f_mem
      always @(posedge clk) if (!f_init && rst_n) begin
        // the engine side of the own-memory handshake (proven in 07): it writes only while it runs
        assume (!e_owe[fg] || (en_run[fg] && e_oacc[fg]));
        assume (!e_oacc[fg] || en_run[fg]);
        if (host_here[fg] || lend[fg]) assert (!e_oacc[fg]);   // own-memory data access never meets another user
        assert (!(host_here[fg] && lend[fg]));          // one user per memory per clock
        if (en[fg]) assert (!lend[fg] && !host_here[fg]); // a running engine's memory serves only it
        if (en[fg]) assert (!f_wen[fg]);                  // and is never written by anyone else
        if (en_run[fg]) assert (!lend_q[fg]);              // no instruction from a memory lent the clock before
        if (lend[fg]) assert (e_bact[fg ^ 1]);             // lent only when the partner asked
        cover (lend[fg] && e_bwe[fg ^ 1]);                 // a buffer write
        cover (en[fg] && lend_q[fg]);                      // the engine waits one clock after lending
      end
    end
  endgenerate
  genvar fp;
  generate
    for (fp = 0; fp < 8; fp = fp + 1) begin : f_pin
      always @(posedge clk) if (!f_init && rst_n)
        begin
          if (uio_oe[fp]) assert (e_own[0][fp] || e_own[1][fp] || e_own[2][fp] || e_own[3][fp]);  // only owned pins drive
          // shared pins combine as a wired AND: an owner that drives low always wins, and a pin is high
          // only if no owner drives it low
          if ((e_own[0][fp] && e_pdir[0][fp] && !e_pout[0][fp]) || (e_own[1][fp] && e_pdir[1][fp] && !e_pout[1][fp]) ||
              (e_own[2][fp] && e_pdir[2][fp] && !e_pout[2][fp]) || (e_own[3][fp] && e_pdir[3][fp] && !e_pout[3][fp]))
            assert (uio_oe[fp] && !uio_out[fp]);
          else if (uio_oe[fp]) assert (uio_out[fp]);
        end
    end
  endgenerate
`endif
