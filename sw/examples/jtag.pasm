; JTAG (IEEE 1149.1) bit engine. Each TCK cycle drives TMS and TDI and samples TDO.
; Pins: OUT_BASE = TDI, OUT_BASE+1 = TMS, SIDE_BASE = TCK, IN_BASE = TDO.
; Configuration: AUTOPULL, OUT_RIGHT=1, PULL_THRESH=16 (8 TCK cycles per word: bit 2k = TDI,
; bit 2k+1 = TMS), AUTOPUSH, IN_RIGHT=1, PUSH_THRESH=8 (8 TDO bits per word, first bit in bit 0).
; The host library (pemu.library.jtag_*) turns TAP operations into these words.
.program jtag
.side_set 1
.wrap_target
    out pins, 2     side 0 [1]  ; TDI / TMS change while TCK is low
    in pins, 1      side 1 [1]  ; TCK rises: the target samples TDI / TMS, we sample TDO
.wrap
