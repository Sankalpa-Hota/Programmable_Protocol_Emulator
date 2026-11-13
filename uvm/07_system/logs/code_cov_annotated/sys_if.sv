//      // verilator_coverage annotation
        // Board around the chip: the host SPI pins, every engine pin as the outside world sees it (lines),
        // and what the protocol agents drive. Resolution follows the pin bus of the cocotb benches:
        //   pins 0-7 (uio): open-drain pins are low if the chip drives low or an agent pulls low, else high;
        //                   push-pull pins follow the chip when it drives, else the agent, else the pull-up.
        //   pins 11-15 (ui[7:3]): the agent's value.   pins 9-15 outputs: uo[7:1].
 710282 interface sys_if (input logic clk);
~000020   logic       rst_n;
~044656   logic [7:0] ui_in, uo_out, uio_in, uio_out, uio_oe;
 044656   logic       h_sck, h_csn, h_mosi;            // host SPI (ui[0], ui[1], ui[2]); MISO is uo[0]
~003853   logic [15:0] m_en, m_val, m_low;             // agent drive enable, value, open-drain pull-low
~000001   logic [15:0] open_drain;
~003872   logic [15:0] lines;
 000020   real        half_ns = 10.0;
        
 034424   function automatic void drive(int p, bit v); m_en[p] = 1; m_val[p] = v; endfunction
 000004   function automatic void release_pin(int p); m_en[p] = 0; endfunction
 000105   function automatic void pull_low(int p, bit on); m_low[p] = on; endfunction
%000000   function automatic bit line(int p); return lines[p]; endfunction
        
 3279906   always_comb begin
 52478496     for (int p = 0; p < 16; p++) begin
 26239248       if (p < 8) begin
 999508         if (open_drain[p]) lines[p] = !((uio_oe[p] && !uio_out[p]) || m_low[p]);
 1285514         else if (uio_oe[p]) lines[p] = uio_out[p];
 22434357         else if (m_en[p]) lines[p] = m_val[p];
 22434357         else lines[p] = 1'b1;
 24241670       end else if (p >= 11 && m_en[p]) lines[p] = m_val[p];
 24241670       else lines[p] = uo_out[p - 8];
            end
          end
          assign uio_in = lines[7:0];
          assign ui_in  = {m_en[15] ? m_val[15] : 1'b0, m_en[14] ? m_val[14] : 1'b0, m_en[13] ? m_val[13] : 1'b0,
                           m_en[12] ? m_val[12] : 1'b0, m_en[11] ? m_val[11] : 1'b0, h_mosi, h_csn, h_sck};
        endinterface
        
