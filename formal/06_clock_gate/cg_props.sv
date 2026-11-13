// Glitch-freedom of the clock gate (pemu_cg, the latch model used for simulation; the real chip uses the
// IHP latch-based gate cell sg13cmos5l_lgcp_1, which has the same structure). The clock and the enable are
// free signals that may change at any global step (clk2fflogic), so every ordering of edges is explored.
module cg_props (input wire clk, input wire en);
  wire gclk;
  pemu_cg dut (.clk(clk), .en(en), .gclk(gclk));
  reg f_past_valid = 0, p_clk = 0, p_gclk = 0, p_en = 0;
  reg en_low = 0;                                  // the enable as last seen while the clock was low
  always @($global_clock) begin
    f_past_valid <= 1;
    p_clk <= clk; p_gclk <= gclk; p_en <= en;
    if (!clk) en_low <= en;
  end
  always @($global_clock) if (f_past_valid) begin
    assert (!gclk || clk);                                      // high only while the clock is high
    if (p_clk && clk) assert (gclk == p_gclk);                   // no change while the clock stays high
    if (!p_gclk && gclk) assert (!p_clk && clk);                 // rises only with the clock
    if (!p_clk && clk) assert (gclk == en_low);                  // passes exactly the enable latched while low
    cover (!p_clk && clk && gclk);                               // a pulse passes
    cover (!p_clk && clk && !gclk);                              // a pulse is blocked
    cover (p_clk && clk && (en != p_en));                        // the enable changes while the clock is high
  end
endmodule
