/*
 * Copyright (c) 2026 The PEMU team
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none

// Integrated clock gate: gclk pulses only in cycles where en was 1 at the rising edge.
// About 97% of the chip's power is clock power (flip-flop clock pins and the clock tree);
// most registers change rarely, so gating their clock saves power and removes the
// hold-value multiplexer in front of every gated flop.
//
//   ASIC build  : the IHP latch-based gating cell sg13cmos5l_lgcp_1 (glitch-free)
//   SIM         : the same behaviour with a transparent-low latch and an AND gate
//   CG_AS_ENABLE: no gating at all, gclk = clk; the gated always blocks are then written so
//                 that the register keeps its value when en is 0 (see PEMU_CG_HOLD in the
//                 users). The formal equivalence check uses this mode to prove that every
//                 gated register only ever changes when its enable is 1.
module pemu_cg (
    input  wire clk,
    input  wire en,
    output wire gclk
);

`ifdef CG_AS_ENABLE
  assign gclk = clk;
  wire _unused = en;
`elsif SIM
  reg en_l;
  always @(clk or en) if (!clk) en_l = en;
  assign gclk = clk & en_l;
`else
  sg13cmos5l_lgcp_1 u_icg (.CLK(clk), .GATE(en), .GCLK(gclk));
`endif

endmodule
