"""WS2812 LEDs on uo[7] (engine pin 15) from engine 3: red, green, blue on the first three LEDs."""
from pemu_mpy import demo_board, Config, clkdiv_for
from programs import PROGRAMS

LED = 15
chip = demo_board()
chip.load(3, PROGRAMS["ws2812"], Config(side_base=LED, autopull=1, out_right=0, pull_thresh=8),
          own=1 << LED, clkdiv=clkdiv_for(1 / 120e-9))   # 120 ns tick
chip.start(0b1000)
chip.push(3, [0x00, 0x40, 0x00,   0x40, 0x00, 0x00,   0x00, 0x00, 0x40])   # G R B per LED
print("sent 3 LEDs")
