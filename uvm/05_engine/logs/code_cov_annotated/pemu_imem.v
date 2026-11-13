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
 158605     input  wire        clk,
 016250     input  wire [5:0]  addr,
 027370     input  wire        ren,          // read: the output register loads mem[addr] (or wdata on a write)
 000300     input  wire        wen,
 003386     input  wire [15:0] wdata,
 008806     output wire [15:0] rdata
        );
        
        `ifdef PEMU_IMEM_FLOPS
          reg [15:0] mem [0:63];
 008806   reg [15:0] q;
 158605   always @(posedge clk) begin
 012942     if (wen) begin
 012942       mem[addr] <= wdata;
~012942       if (ren) q <= wdata;              // write-through, like the macro with REN = 1
 080827     end else if (ren) begin
 064836       q <= mem[addr];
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
        
