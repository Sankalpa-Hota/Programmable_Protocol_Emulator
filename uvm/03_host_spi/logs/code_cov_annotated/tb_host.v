//      // verilator_coverage annotation
        `default_nettype none
        `timescale 1ns / 1ps
        
        // Block wrapper for pemu_host_spi: input synchronizer (as on the chip), a 256 x 16
        // register array, a 64 x 16 program memory and four TX / RX FIFO pairs. The testbench
        // reads TX FIFOs and fills RX FIFOs through the tb_* ports.
        module tb_host (
 1049451     input  wire        clk,
~000006     input  wire        rst_n,
 065236     input  wire        sck,
 001097     input  wire        csn,
 009646     input  wire        mosi,
 003417     output wire        miso,
 000080     input  wire [3:0]  tb_tx_pop,
 000031     output wire [63:0] tb_tx_data,
 000025     output wire [3:0]  tb_tx_empty,
 000120     input  wire [3:0]  tb_rx_push,
 000117     input  wire [15:0] tb_rx_data,
~000344     output reg  [7:0]  err_count
        );
        
 065236   wire [2:0] s;
          pemu_sync #(.WIDTH(3)) u_sync (.clk(clk), .rst_n(rst_n), .d({mosi, csn, sck}), .q(s));
        
 000686   wire        reg_we, imem_we, err_set;
 001133   wire [7:0]  reg_addr;
 009646   wire [15:0] reg_wdata, imem_wdata;
 001133   wire [7:0]  imem_addr;
 000602   wire        imem_re;
 000093   wire [3:0]  tx_push, tx_full, rx_pop, rx_empty;
 009646   wire [15:0] tx_wdata;
 000026   wire [63:0] rx_rdata;
        
          reg [15:0] regs [0:255];
          reg [15:0] imem [0:255];
 000042   reg [15:0] imem_q;                     // synchronous read, like the SRAM
        
          integer k;
 1049451   always @(posedge clk) begin
 1049421     if (!rst_n) begin
 007680       for (k = 0; k < 256; k = k + 1) regs[k] <= k * 16'h0101;
 000030       err_count <= 8'd0;
 1049421     end else begin
 1048973       if (reg_we) regs[reg_addr] <= reg_wdata;
 1048735       if (err_set) err_count <= err_count + 8'd1;
            end
          end
        
 1049451   always @(posedge clk) begin
 1048941     if (imem_we) imem[imem_addr] <= imem_wdata;
 1048849     if (imem_re) imem_q <= imem[imem_addr];
          end
        
          pemu_host_spi u_host (
              .clk(clk), .rst_n(rst_n), .sck(s[0]), .csn(s[1]), .mosi(s[2]), .miso(miso),
              .reg_we(reg_we), .reg_addr(reg_addr), .reg_wdata(reg_wdata), .reg_rdata(regs[reg_addr]),
              .imem_we(imem_we), .imem_re(imem_re), .imem_addr(imem_addr), .imem_wdata(imem_wdata), .imem_rdata(imem_q),
              .tx_push(tx_push), .tx_wdata(tx_wdata), .tx_full(tx_full),
              .rx_pop(rx_pop), .rx_rdata(rx_rdata), .rx_empty(rx_empty),
              .err_set(err_set)
          );
        
          genvar g;
          generate
            for (g = 0; g < 4; g = g + 1) begin : f
              pemu_fifo u_tx (.clk(clk), .rst_n(rst_n), .clear(1'b0), .push(tx_push[g]), .din(tx_wdata),
                              .pop(tb_tx_pop[g]), .dout(tb_tx_data[g*16 +: 16]), .full(tx_full[g]), .empty(tb_tx_empty[g]));
              pemu_fifo u_rx (.clk(clk), .rst_n(rst_n), .clear(1'b0), .push(tb_rx_push[g]), .din(tb_rx_data),
                              .pop(rx_pop[g]), .dout(rx_rdata[g*16 +: 16]), .full(), .empty(rx_empty[g]));
            end
          endgenerate
        
        endmodule
        
