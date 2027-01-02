# System bench: protocol programs on the whole chip against independent protocol device models
TOPLEVEL    = tt_um_pemu_protocol_emulator
RTL_SOURCES = project.v pemu_slice.v pemu_engine.v pemu_fifo.v pemu_sync.v pemu_host_spi.v pemu_imem.v pemu_cg.v
MODULE      = test_system
TESTS       = test_uart_tx test_uart_rx test_uart_concurrent_loopback test_spi_modes test_i2c_eeprom test_spi_target test_uart_autobaud test_ps2_rx test_ws2812 test_jtag test_usb_ls_tx test_usb_ls_rx test_eth10_tx test_eth10_link_pulses test_eth10_tx_buf test_eth10_rx_buf test_eth10_loopback test_par8_write test_par8_read test_par8_bus test_can_tx test_can_rx test_nrz_loop test_can_arb test_par8_capture test_par8_ready test_swd test_onewire test_jtag_user_dr test_ps2_host test_concurrent_protocols test_usb_fs_tx test_usb_fs_rx
SEEDS       = 1
BUGS        =
include ../common/cocotb.mk
