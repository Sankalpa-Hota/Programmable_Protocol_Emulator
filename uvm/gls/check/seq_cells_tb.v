`timescale 1ns/1ps
module tb;
  reg clk = 0, d = 0, rb = 0, g = 0; integer i, bad = 0;
  wire q1, q2, gc1, gc2;
  sg13cmos5l_dfrbpq_1 a (.Q(q1), .CLK(clk), .D(d), .RESET_B(rb));
  ours_sg13cmos5l_dfrbpq_1 b (.Q(q2), .CLK(clk), .D(d), .RESET_B(rb));
  sg13cmos5l_lgcp_1 c (.GCLK(gc1), .CLK(clk), .GATE(g));
  ours_sg13cmos5l_lgcp_1 e (.GCLK(gc2), .CLK(clk), .GATE(g));
  always #10 clk = ~clk;
  initial begin
    #3 rb = 0; #25 rb = 1;
    for (i = 0; i < 20000; i = i + 1) begin
      #5 d = $random; g = $random; if (($random & 63) == 0) rb = 0; else rb = 1;   // inputs change 5 ns from an edge
      #5; if (q1 !== q2 || gc1 !== gc2) begin bad = bad + 1; if (bad < 5) $display("MISMATCH t=%0t q %b %b gclk %b %b", $time, q1, q2, gc1, gc2); end
    end
    $display("sequential cells: %0d samples, mismatches %0d", i, bad); $finish;
  end
endmodule
