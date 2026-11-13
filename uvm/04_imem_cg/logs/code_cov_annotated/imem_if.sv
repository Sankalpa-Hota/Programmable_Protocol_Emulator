//      // verilator_coverage annotation
~009045 interface imem_if (input logic clk, input logic rst_n);
 002282   logic [5:0]  addr;
 001885   logic        ren, wen;
 002309   logic [15:0] wdata, rdata;
 004565   logic        en, gclk;          // clock gate: enable in, gated clock out
        endinterface
        
