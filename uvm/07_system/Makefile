MOD      = 07_system
USE_PY   = 1
RTL      = ../../src/project.v ../../src/pemu_slice.v ../../src/pemu_engine.v ../../src/pemu_fifo.v ../../src/pemu_sync.v \
           ../../src/pemu_host_spi.v ../../src/pemu_imem.v ../../src/pemu_cg.v
TB_FILES = sys_if.sv sys_pkg.sv sys_tb_top.sv
TESTS    = test_uart_tx test_uart_rx test_uart_concurrent_loopback test_spi_modes test_i2c_eeprom test_spi_target \
           test_uart_autobaud test_ps2_rx test_ws2812 test_jtag test_usb_ls_tx test_usb_ls_rx test_eth10_tx \
           test_eth10_link_pulses test_eth10_tx_buf test_eth10_rx_buf test_eth10_loopback \
           test_uart_rx_break test_usb_ls_tx_bad_pid test_eth10_rx_errors \
           test_par8_write test_par8_read test_par8_bus test_par8_capture test_par8_ready test_can_tx test_can_rx \
           test_can_arb test_nrz_loop test_swd test_onewire test_jtag_user_dr test_ps2_host test_concurrent_protocols \
           test_usb_fs_tx test_usb_fs_rx
SEEDS    = 1

include ../common/sim.mk

bugs:
	@echo "planted RTL bugs are checked by the block and engine benches" > logs/bugs.txt
