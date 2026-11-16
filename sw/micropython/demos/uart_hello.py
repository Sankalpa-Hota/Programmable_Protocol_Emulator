"""UART TX: send "PEMU" at 115200 baud, 8N1, on uo[1] (engine pin 9) from engine 0."""
from pemu_mpy import demo_board, Config, clkdiv_frac_for, CHIP_ID
from programs import PROGRAMS

TX = 9
chip = demo_board()
print("chip id 0x%04x (expect 0x%04x)" % (chip.chip_id(), CHIP_ID))
div, frac = clkdiv_frac_for(8 * 115200)                  # 8 ticks per bit
chip.load(0, PROGRAMS["uart_tx"], Config(out_right=1, out_base=TX, set_base=TX, set_count=1),
          own=1 << TX, clkdiv=div, clkfrac=frac)
chip.start(0b0001)
chip.push(0, b"PEMU\r\n")
print("sent PEMU on uo[1]")
