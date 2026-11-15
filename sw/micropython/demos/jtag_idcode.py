"""JTAG: read the 32-bit IDCODE of a target at 1 MHz TCK from engine 0.
TDI = uio[0], TMS = uio[1], TCK = uio[2], TDO = uio[3]."""
from pemu_mpy import demo_board, Config, clkdiv_for, jtag_words, jtag_idcode_sequence
from programs import PROGRAMS

TDI, TMS, TCK, TDO = 0, 1, 2, 3
chip = demo_board()
chip.load(0, PROGRAMS["jtag"], Config(out_base=TDI, side_base=TCK, in_base=TDO, autopull=1, out_right=1,
                                      pull_thresh=0, autopush=1, in_right=1, push_thresh=8),
          own=(1 << TDI) | (1 << TMS) | (1 << TCK), clkdiv=clkdiv_for(4 * 1_000_000))
chip.start(0b0001)
pairs, first = jtag_idcode_sequence()
words = jtag_words(pairs)
chip.push(0, words)
tdo = []
for w in chip.pop(0, len(words)):
    tdo += [(w >> k) & 1 for k in range(8)]
idcode = sum(b << k for k, b in enumerate(tdo[first:first + 32]))
print("IDCODE 0x%08x" % idcode)
