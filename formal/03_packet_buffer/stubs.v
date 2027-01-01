// Stubs for the top-level glue proofs: every output of an engine slice and of the host SPI interface is a
// free value at every clock ((* anyseq *)), so the properties hold for any engine program and host action.
module pemu_slice #(
    parameter FIFO_DEPTH = 4, parameter HAS_PBUF = 1, parameter HAS_LINE_CODER = 1,
    parameter HAS_CRC = 1, parameter CLKDIV_WIDTH = 16) (
    input wire clk,
    input wire rst_n,
    input wire enable,
    input wire restart,
    input wire fifo_clear,
    input wire cfg_we,
    input wire [3:0] cfg_addr,
    input wire [15:0] cfg_wdata,
    output wire [15:0] cfg_rdata,
    output wire [7:0] fetch_pc,
    output wire fetch_en,
    output wire own_we,
    output wire own_acc,
    input wire [15:0] instr,
    output wire [7:0] buf_addr,
    output wire buf_we,
    output wire [15:0] buf_wdata,
    output wire buf_act,
    output wire buf_rd,
    input wire buf_ok,
    input wire buf_rvalid,
    input wire [15:0] buf_q,
    input wire [15:0] pins_in,
    output wire [15:0] pins_out,
    output wire [15:0] pins_dir,
    output wire [15:0] own,
    input wire [7:0] irq_in,
    output wire [7:0] irq_set,
    output wire [7:0] irq_clr,
    input wire tx_push,
    input wire [15:0] tx_wdata,
    output wire tx_full,
    output wire [3:0] tx_level,
    output wire [3:0] rx_level,
    input wire rx_pop,
    output wire [15:0] rx_rdata,
    output wire rx_empty,
    output wire stalled);
  (* anyseq *) wire [15:0] a_cfg_rdata;  assign cfg_rdata = a_cfg_rdata;
  (* anyseq *) wire [7:0] a_fetch_pc;  assign fetch_pc = a_fetch_pc;
  (* anyseq *) wire a_fetch_en;  assign fetch_en = a_fetch_en;
  (* anyseq *) wire a_own_we;  assign own_we = a_own_we;
  (* anyseq *) wire a_own_acc;  assign own_acc = a_own_acc;
  (* anyseq *) wire [7:0] a_buf_addr;  assign buf_addr = a_buf_addr;
  (* anyseq *) wire a_buf_we;  assign buf_we = a_buf_we;
  (* anyseq *) wire [15:0] a_buf_wdata;  assign buf_wdata = a_buf_wdata;
  (* anyseq *) wire a_buf_act;  assign buf_act = a_buf_act;
  (* anyseq *) wire a_buf_rd;  assign buf_rd = a_buf_rd;
  (* anyseq *) wire [15:0] a_pins_out;  assign pins_out = a_pins_out;
  (* anyseq *) wire [15:0] a_pins_dir;  assign pins_dir = a_pins_dir;
  (* anyseq *) wire [15:0] a_own;  assign own = a_own;
  (* anyseq *) wire [7:0] a_irq_set;  assign irq_set = a_irq_set;
  (* anyseq *) wire [7:0] a_irq_clr;  assign irq_clr = a_irq_clr;
  (* anyseq *) wire a_tx_full;  assign tx_full = a_tx_full;
  (* anyseq *) wire [3:0] a_tx_level;  assign tx_level = a_tx_level;
  (* anyseq *) wire [3:0] a_rx_level;  assign rx_level = a_rx_level;
  (* anyseq *) wire [15:0] a_rx_rdata;  assign rx_rdata = a_rx_rdata;
  (* anyseq *) wire a_rx_empty;  assign rx_empty = a_rx_empty;
  (* anyseq *) wire a_stalled;  assign stalled = a_stalled;
endmodule

module pemu_host_spi (
    input wire clk,
    input wire rst_n,
    input wire sck,
    input wire csn,
    input wire mosi,
    output wire miso,
    output wire reg_we,
    output wire [7:0] reg_addr,
    output wire [15:0] reg_wdata,
    input wire [15:0] reg_rdata,
    output wire imem_we,
    output wire [9:0] imem_addr,
    output wire imem_re,
    output wire [15:0] imem_wdata,
    input wire [15:0] imem_rdata,
    output wire [3:0] tx_push,
    output wire [15:0] tx_wdata,
    input wire [3:0] tx_full,
    output wire [3:0] rx_pop,
    input wire [63:0] rx_rdata,
    input wire [3:0] rx_empty,
    output wire err_set);
  (* anyseq *) wire a_miso;  assign miso = a_miso;
  (* anyseq *) wire a_reg_we;  assign reg_we = a_reg_we;
  (* anyseq *) wire [7:0] a_reg_addr;  assign reg_addr = a_reg_addr;
  (* anyseq *) wire [15:0] a_reg_wdata;  assign reg_wdata = a_reg_wdata;
  (* anyseq *) wire a_imem_we;  assign imem_we = a_imem_we;
  (* anyseq *) wire [9:0] a_imem_addr;  assign imem_addr = a_imem_addr;
  (* anyseq *) wire a_imem_re;  assign imem_re = a_imem_re;
  (* anyseq *) wire [15:0] a_imem_wdata;  assign imem_wdata = a_imem_wdata;
  (* anyseq *) wire [3:0] a_tx_push;  assign tx_push = a_tx_push;
  (* anyseq *) wire [15:0] a_tx_wdata;  assign tx_wdata = a_tx_wdata;
  (* anyseq *) wire [3:0] a_rx_pop;  assign rx_pop = a_rx_pop;
  (* anyseq *) wire a_err_set;  assign err_set = a_err_set;
endmodule
