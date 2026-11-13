//      // verilator_coverage annotation
        /*
         * Copyright (c) 2026 The PEMU team
         * SPDX-License-Identifier: Apache-2.0
         */
        
        `default_nettype none
        
        // Program memory of one engine: 64 x 16, synchronous read (data appears the clock after the
        // address), one port. Normally the IHP RM_IHPSG13_1P_64x16_c2 SRAM macro; with
        // PEMU_IMEM_FLOPS defined, a flip-flop memory with exactly the same timing (fallback, and
        // for quick simulation without the PDK model).
        module pemu_imem (
 054779     input  wire        clk,
 006741     input  wire [5:0]  addr,
 007948     input  wire        ren,          // read: the output register loads mem[addr] (or wdata on a write)
 000113     input  wire        wen,
 001279     input  wire [15:0] wdata,
 003767     output wire [15:0] rdata
        );
        
        `ifdef PEMU_IMEM_FLOPS
          reg [15:0] mem [0:63];
 003767   reg [15:0] q;
 054779   always @(posedge clk) begin
 004853     if (wen) begin
 004853       mem[addr] <= wdata;
~004853       if (ren) q <= wdata;              // write-through, like the macro with REN = 1
 026219     end else if (ren) begin
 026219       q <= mem[addr];
            end
          end
          assign rdata = q;
        `else
          RM_IHPSG13_1P_64x16_c2 u_sram (
              .A_CLK(clk),
              .A_MEN(ren || wen),
              .A_WEN(wen),
              .A_REN(ren),
              .A_ADDR(addr),
              .A_DIN(wdata),
              .A_DLY(1'b1),
              .A_DOUT(rdata)
          );
        `endif
        
        endmodule
        
