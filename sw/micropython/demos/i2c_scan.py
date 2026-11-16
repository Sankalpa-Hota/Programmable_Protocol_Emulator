"""I2C bus scan at 100 kHz from engine 1: SDA = uio[4], SCL = uio[5]. Needs pull-ups on both lines."""
from pemu_mpy import demo_board, Config, clkdiv_for, i2c_start, i2c_write, i2c_stop
from programs import PROGRAMS

SDA, SCL = 4, 5
chip = demo_board()
prog = PROGRAMS["i2c_controller"]
chip.load(1, prog, Config(out_base=SDA, set_base=SDA, set_count=1, in_base=SDA, side_base=SCL, side_dir=1),
          own=(1 << SDA) | (1 << SCL), clkdiv=clkdiv_for(8 * 100_000))
chip.start(0b0010)
found = []
for addr in range(0x08, 0x78):
    chip.push(1, [i2c_start(prog), i2c_write(prog, addr << 1), i2c_stop(prog)])
    ack = chip.pop(1, 1)
    if ack and ack[0] == 0:                             # 0 = the target acknowledged
        found.append(addr)
print("devices:", ["0x%02x" % a for a in found])
