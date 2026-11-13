// Item 2: known state after reset. Two copies of the whole chip start from independent arbitrary states
// (every flop and memory word, including the unreset FIFO data words); both see the same inputs, with
// rst_n low for the first 3 clocks. After reset their outputs must be equal at every clock, so no
// output depends on the power-up state.
module reset_props (input wire clk, input wire [7:0] ui_in, input wire [7:0] uio_in, input wire rst_n_in);
  reg [3:0] f_n = 0;
  always @(posedge clk) if (f_n != 4'd15) f_n <= f_n + 4'd1;
  wire rst_n = (f_n < 4'd3) ? 1'b0 : rst_n_in;
  wire [7:0] a_uo, a_uio, a_oe, b_uo, b_uio, b_oe;
  tt_um_pemu_protocol_emulator a (.ui_in(ui_in), .uo_out(a_uo), .uio_in(uio_in), .uio_out(a_uio), .uio_oe(a_oe),
                                  .ena(1'b1), .clk(clk), .rst_n(rst_n));
  tt_um_pemu_protocol_emulator b (.ui_in(ui_in), .uo_out(b_uo), .uio_in(uio_in), .uio_out(b_uio), .uio_oe(b_oe),
                                  .ena(1'b1), .clk(clk), .rst_n(rst_n));
  always @(posedge clk) if (f_n >= 4'd3) begin
    assert (a_uo == b_uo);
    assert (a_oe == b_oe);
    assert ((a_uio & a_oe) == (b_uio & b_oe));   // driven bidirectional pins
  end
endmodule
