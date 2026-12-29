# 08 Program memory and the IHP SRAM

## What it is

Each of the four engines has its own **program memory** of 256 words of 16 bits: one word per instruction. The host writes a program into it over SPI while the engine is stopped; the engine then reads one instruction from it every clock while it runs.

The memories are not built from flip-flops. Each one is a hard **SRAM macro** from the IHP open PDK, `RM_IHPSG13_1P_256x16_c2_bm_bist`: a ready-made, pre-drawn block of memory cells with its own address decoder and sense amplifiers, placed on the chip as one rectangle. The four macros are the instances `imem0.u_sram` to `imem3.u_sram` in `src/project.v`, each wrapped by `src/pemu_imem.v`.

Example: the program `loop: out pins, 8` / `jmp loop` is two words, 0x3007 at address 0 and 0x0000 at address 1 of engine 0. The host sends `50 00 30 07 00 00` (WRITE_IMEM, address 0, two words), then restarts and enables the engine.

## Where it sits

```pins
block: pemu_imem (x4) | src/pemu_imem.v · RM_IHPSG13_1P_256x16_c2_bm_bist · 236.8 x 118.78 um
in: A_ADDR[7:0] | engine fetch_pc, or the host address when the engine is stopped | word to read or write
in: A_DIN[15:0], A_WEN | host interface (WRITE_IMEM) | instruction to store
in: A_CLK | chip clock | every access is synchronous
out: A_DOUT[15:0] | engine instr input, and the host interface (READ_IMEM) | the word at the address of the previous clock
```

```hflow
Host SPI | WRITE_IMEM, READ_IMEM -address bits 7:6 = engine-> Address select | host or engine | you -A_ADDR-> SRAM n | 256 x 16 -A_DOUT-> Engine n | instr
```

## The macro

| Property | Value |
|---|---|
| Cell | `RM_IHPSG13_1P_256x16_c2_bm_bist` (IHP SG13 CMOS5L SRAM library) |
| Size | 256 words x 16 bits, 236.8 x 118.78 um, about 28,130 um^2 |
| Ports | one port: `A_CLK`, `A_MEN` (enable), `A_WEN` (write), `A_REN` (read), `A_ADDR[7:0]`, `A_DIN[15:0]`, `A_DOUT[15:0]`, `A_DLY`; plus a write mask (all bits on) and a self-test port (tied off) |
| Read | synchronous: the address is captured at a rising clock edge, the word appears on `A_DOUT` after that edge and stays there until the next access |
| Write | at the clock edge with `A_WEN = 1`; with `A_REN = 1` too, the written word also appears on `A_DOUT` (write-through) |
| PEMU ties | `A_MEN = 1`, `A_REN = 1`, `A_DLY = 1` (the IHP model requires `A_DLY` high) |

Because `A_REN` is tied to 1, every macro reads its addressed word on every clock. The macro's exact clock-to-output delay comes from the PDK timing libraries (typical, fast and slow corners, listed in `src/config.json`) and is checked by static timing in the flow. For simulation, the IHP behavioural model is used unchanged (`test/models/`, compiled with `-DFUNCTIONAL`); for synthesis and linting `src/sram_bb.v` declares the macro as a black box.

## From 64 to 256 words

The first complete chip used the 64 x 16 macro. Four times the words cost only 1.85 times the area (28,127 against 15,240 um^2), because the decoder, sense amplifiers and port are there once either way. The larger macro has the same width, 236.8 um, and the same positions of its power stripes, so the floorplan and the power connection stayed as they were; the four macros take 51,500 um^2 more of the die in total. What it buys: a USB device, or an I2C device with a register file, fits in one or two engines and answers without the host.

## Why an SRAM macro (the measured case)

The first version (v1) had one 64-word flip-flop memory shared by the four engines, with four read ports. Synthesis showed that the memory and its four 64-to-1 read multiplexers were the largest single cost of the whole chip (`results/synth/area_flops64_v1.txt`, Yosys with the IHP `sg13cmos5l` library):

| Version | Standard cells (um^2) | Macros (um^2) | Total (um^2) | Program words |
|---|---|---|---|---|
| v1: one shared 64 x 16 flip-flop memory, 4 read ports | 463,600 | 0 | 463,600 | 64 shared |
| **v2: four 64 x 16 SRAM macros, one per engine** | 278,800 | 4 x 15,240 = 61,000 | **339,800** | **256**, 64 per engine |
| one 256 x 16 macro shared by all engines | | 28,127 | | 256, but one port for four engines |

v2 is 27% smaller in total and holds four times as many instructions. v1 needed 3,076 flip-flops; storage alone was 1,024 of them plus the read multiplexers. The memory also stopped being a capacity problem: in v1 the I2C controller program (44 words) used two thirds of the shared memory, so it could not run next to another long protocol.

The single 256-word macro is even smaller, but it has only one port. Four engines that each fetch an instruction every clock would have to take turns, running at a quarter of the speed, or need instruction caches. Rejected (see 14 PPA and physical design, A14).

## How it works

### Fetch-ahead: no extra cycle

A synchronous memory delivers data one clock after it receives the address. A naive design would therefore add a fetch stage: the engine would wait a clock after every jump. PEMU avoids it by presenting, in each clock, the address of the instruction it will need **after** the coming edge:

| Situation in this clock | `fetch_pc` sent to the SRAM |
|---|---|
| restart | the start address START |
| pin event fires | the event vector address |
| an instruction completes | the next PC (PC + 1, the wrap target, or the jump target) |
| otherwise (stalled, delayed, between ticks, disabled) | the current PC |

At the clock edge the PC register and the SRAM's address register load the same value, so in every clock `A_DOUT` holds the instruction at the current PC. The instruction set and the one-instruction-per-tick timing did not change. The cost is one longer timing path: SRAM output, decode, next-PC logic, SRAM address. Static timing checks it (14 PPA and physical design, P2).

The waveform is from `tb/03_engine/logs/test_coder_manchester_s1_wave.txt`, log cycles 4 to 21 shown as 0 to 17. The engine bench uses the real IHP SRAM model. In cycles 1 and 2 the host writes 0x3007 and 0x0000 and the words appear on the output at once (write-through). Restart is in cycle 3, so cycle 4 already shows the instruction at address 0. In cycle 10 the PC moves to 1 and the instruction changes **in the same cycle** to 0x0000 (`jmp 0`); in cycle 16 the jump returns to 0 and the instruction is 0x3007 again. There is no bubble after the jump.

```wave
clk     | pppppppppppppppppp
en      | 000011111111111111
restart | 000100000000000000
pc      | =.........=.....=. | 0 1 0
instr   | x===......=.....=. | 3007 0000 3007 0000 3007
```

### One port, and the host-access guard

The macro has a single port, and while an engine runs it uses that port every clock. So the rule is: **the host may read or write an engine's memory only while that engine is stopped** (its CTRL enable bit is 0). In the top level, for each engine n:

- `host_here[n]` is high when the host accesses memory (read or write), address bits [7:6] equal n, and engine n is not enabled. It switches the SRAM address from `fetch_pc` to the host address.
- The SRAM write enable is `host_here[n]` AND the host's write strobe.
- If the host accesses the memory of an engine that **is** enabled, the access is refused (`imem_blocked`) and the sticky flag HOST_ERR is set (see 09 Pins, registers and IRQ flags). The engine is not disturbed.

```schemdraw
d += (m := elm.Multiplexer(pins=[elm.IcPin(name='0', side='L', anchorname='i0'), elm.IcPin(name='1', side='L', anchorname='i1'), elm.IcPin(side='B', anchorname='sel'), elm.IcPin(side='R', anchorname='o')], size=(1.2, 2.4)).right().at((4, 2)).anchor('i0'))
d += elm.Line().at(m.i1).left(1.4)
d += elm.Dot(open=True).label('host address', 'left')
d += elm.Line().at(m.i0).left(1.4)
d += elm.Dot(open=True).label('fetch_pc', 'left')
d += (g := logic.And(inputs=3, inputnots=[3]).right().at((1.6, -0.6)).anchor('out'))
for pin, dy, name in ((g.in1, 0.5, 'access'), (g.in2, 0.0, 'sel = n'), (g.in3, -0.5, 'EN[n]')):
    d += elm.Line().at(pin).to((pin[0] - 0.4, pin[1]))
    d += elm.Line().at((pin[0] - 0.4, pin[1])).to((pin[0] - 0.4, pin[1] + dy))
    d += elm.Line().at((pin[0] - 0.4, pin[1] + dy)).to((pin[0] - 0.9, pin[1] + dy))
    d += elm.Dot(open=True).at((pin[0] - 0.9, pin[1] + dy)).label(name, 'left')
d += elm.Line().at(g.out).to((m.sel[0], g.out[1])).label('host_here', 'top')
d += elm.Dot().at((m.sel[0], g.out[1]))
d += elm.Line().at((m.sel[0], g.out[1])).to(m.sel)
d += (s := elm.Ic(pins=[elm.IcPin(name='A_WEN', side='L', anchorname='wen'), elm.IcPin(name='A_ADDR', side='L', anchorname='addr'), elm.IcPin(name='A_DOUT', side='R', anchorname='q')], size=(3.0, 2.4)).right().at((m.o[0] + 4.2, m.o[1])).anchor('addr').label('SRAM of engine n', 'top'))
d += elm.Line().at(m.o).to(s.addr)
d += (w := logic.And(inputs=2).right().at((s.wen[0] - 0.4, s.wen[1])).anchor('out'))
d += elm.Line().at(w.out).to(s.wen)
xb = w.in1[0] - 0.8
d += elm.Line().at((m.sel[0], g.out[1])).to((xb, g.out[1]))
d += elm.Line().at((xb, g.out[1])).to((xb, w.in2[1]))
d += elm.Line().at((xb, w.in2[1])).to(w.in2)
d += elm.Line().at(w.in1).left(0.4)
d += elm.Dot(open=True).label('write', 'top')
d += elm.Line().at(s.q).right(0.6)
d += elm.Dot(open=True).label('instr', 'right')
```

Two details make this safe:

- After a host access the SRAM output shows the host's word, not the instruction at PC. A `dirty` flag per memory forces one restore read of `fetch_pc` on the next clock, so the output is correct one clock after the access ends, long before the host can finish another SPI command and enable the engine.
- A host read returns one clock after the address is presented; the host interface's extra pipeline step `ld2` and the registered engine select `imem_sel_q` handle this (see 07 Host interface).

The alternative, letting the host steal cycles from a running engine, would make the engine's timing depend on host traffic and break the exact-timing promise. A dual-port memory would avoid the rule, but the macro used here is single-port, and the rule costs nothing in practice: programs are loaded before a protocol starts.

### Read enable: a read only when the output must change

Each read of the 256 x 16 memory costs 14.2 pJ (from its liberty file). In run 16, with the smaller memory at 11 pJ, the read enable was tied to 1, so the four memories read every clock, about 2.2 mW at 50 MHz, which the flow's power estimate did not include. The read enable is now:

| Case | Read when |
|---|---|
| owner engine running | its PC can change this clock (`fetch_en`: reset, restart, event or tick) |
| host access | always |
| after the host or a borrowing engine used the memory | once (the `dirty` flag), to restore the instruction at PC |
| lent as packet buffer | on the first lent clock and in the clock after the borrower's pointer moved |

Otherwise the output register still holds the word that is needed, so no read is made. On protocol traffic the memories read 0.02 to 0.98 times per clock in total instead of 4 (18).

### Lending: the partner engine's packet buffer

Engines are paired, 0 with 1 and 2 with 3. While engine n is stopped and the host is not using its memory, engine n^1 may use it as a 512-byte buffer with the MEM instructions (02). `lend[n]` switches the SRAM address to the borrower's pointer and the write enable to the borrower's MEM WRITE. Lending starts only after the borrower has tried a MEM instruction, so programs that never use the buffer see the original behaviour.

| Rule | Why |
|---|---|
| the host has priority over the borrower | host loads and read-backs must never fail |
| an engine whose memory was lent last clock waits one clock after it is enabled (`en_run`) | its memory output is a buffer word, not its instruction; the one-clock wait lets the restore read happen |
| the buffer word reaches the borrower through a capture register (`g_bcap`, clocked only while lent) | the first version took it straight off the owner's instruction bus. In place and route the extra long branch to the other engine made the tool add a max-capacitance buffer and a long-wire buffer on the owner's critical fetch path, 0.55 ns together (14). The register costs one clock of read latency, which the MEM READ handshake absorbs (03). |

This was chosen over FIFO chaining and a faster host link because it was the only option that holds a full minimum Ethernet frame (72 bytes on the wire) and it adds no storage (19).

### An engine's own memory as data

`mem read own` and `mem write own` use the engine's own memory while it runs. In that clock `fetch_pc` carries the data pointer instead of the next instruction address (`own_acc`), and `own_we` writes. In the next clock `mbusy` keeps the engine from running the word on the memory output, a read captures that word in the OSR, and the memory reads the instruction at the PC again. So no second port and no extra memory are needed, and the cost is one clock, which a tick of two or more clocks hides. The formal checks (`formal/07_engine`) prove that the word is never run as an instruction and that the access never meets the host or a borrower (`formal/03_packet_buffer`).

### The flip-flop fallback

`src/pemu_imem.v` contains a second implementation, selected with the define `PEMU_IMEM_FLOPS`: a 256 x 16 flip-flop array with a registered output and the same write-through behaviour, so the timing seen by the engine and the host is identical. It is used if the macro causes trouble in the flow, and for quick simulations without the PDK model. Its cost is large: four memories need 16,384 storage flip-flops, about 800,000 um^2 at 49 um^2 per flop in this library, plus the read multiplexers. That does not fit on the die next to the logic, so it is for simulation only.

## Physical placement on the 8 x 4 die

The design uses 8 x 4 Tiny Tapeout tiles: a die of 1724.16 x 710.64 um (about 1,225,000 um^2). The four macros sit side by side along the bottom edge at x = 3.36, 273.12, 542.88 and 812.64 um (y = 3.78 um), set in `src/config.json`; the placer then puts each engine's logic where its connections pull it, and timing-driven placement keeps the cells of the critical SRAM-to-register paths close together. Other macro arrangements were tried and measured (17 Place and route journey). They are placed in orientation **FS** (flipped vertically), which turns their signal pins to face up, towards the logic, while the chip's I/O pins are on the top edge. The macros therefore never sit between the pins and the logic.

```schemdraw
k = 1 / 140
W, H = 1724.16 * k, 710.64 * k
def box(x0, y0, x1, y1, color='black', lw=1.3):
    global d
    d += elm.Line(color=color, lw=lw).at((x0, y0)).to((x1, y0))
    d += elm.Line(color=color, lw=lw).at((x1, y0)).to((x1, y1))
    d += elm.Line(color=color, lw=lw).at((x1, y1)).to((x0, y1))
    d += elm.Line(color=color, lw=lw).at((x0, y1)).to((x0, y0))
x = 6.15
while x < 1724.16:
    d += elm.Line(color='#e8a33d', lw=0.6).at((x * k, 0)).to((x * k, H))
    x += 44.96
box(0, 0, W, H, lw=1.6)
for n, mx in enumerate((3.36, 273.12, 542.88, 812.64)):
    box(mx * k, 3.78 * k, (mx + 236.8) * k, (3.78 + 118.78) * k, color='#1f4e8c', lw=1.6)
for p in range(27):
    px = (29.8 + p * 6.2) * k
    d += elm.Line(lw=1.0).at((px, H)).to((px, H - 0.15))
def plate(cx, cy, w, h=0.32):
    global d
    d += elm.Rect(corner1=(cx - w / 2, cy - h / 2), corner2=(cx + w / 2, cy + h / 2), fill='white').at((0, 0)).theta(0).color('white')
d += elm.Label().at((191 * k + 1.6, H + 0.35)).label('I/O pins: top edge, x 29 to 191 um', fontsize=10)
plate(0.5 * W, 0.55 * H, 4.9)
d += elm.Label().at((0.5 * W, 0.55 * H)).label('standard cells: 4 engine slices, host SPI, crossbar', fontsize=10)
for n, mx in enumerate((3.36, 273.12, 542.88, 812.64)):
    d += elm.Rect(corner1=((mx + 118.4) * k - 0.42, (3.78 + 118.78) * k + 0.14), corner2=((mx + 118.4) * k + 0.42, (3.78 + 118.78) * k + 0.46), fill='white').at((0, 0)).theta(0).color('white')
    d += elm.Label().at(((mx + 118.4) * k, (3.78 + 118.78) * k + 0.3)).label('imem%d' % n, fontsize=10)
d += elm.Label().at((0.5 * W, -0.35)).label('1724.16 x 710.64 um; thin vertical lines: Metal4 power stripes', fontsize=10)
```

The x positions are not arbitrary. The macro's power pins are vertical Metal4 columns on an 11.24 um grid, and the tile's power stripes are set to a pitch of 44.96 um (4 x 11.24, `FP_PDN_VPITCH`) with offset 6.15 um. Each macro starts a whole number of stripe pitches from the first column (x = 3.36 + k x 44.96 um), so the same stripe pattern lands on the power columns of all four macros. (k = 0, 6, 12 and 18 here; the two-top, two-bottom arrangement tried in run 17 uses k = 5, 9, 21 and 27.)

### Power: Metal4 columns and the stripe extension step

On the IHP CMOS5L Tiny Tapeout tile the power network is a single layer: vertical Metal4 stripes, with no horizontal straps. The SRAM's power pins are also Metal4 columns. The standard OpenROAD power-grid generator therefore cannot connect the macro by itself (its macro grid would have no shapes and it stops with errors PDN-0232 and PDN-0233), and it trims its stripes around macros.

PEMU uses the recipe of the **Tiny Tapeout CMOS5L SRAM example** (`ttcodebot/ttihp-cmos5l-sram-example`), which is adapted from **Ken Pettit's** CMOS5L SRAM design (`kdp1965/ihp-um-janestreet-prism`, Apache-2.0):

- `src/pdn_cfg.tcl`: the flow's power-grid script without the per-macro grid.
- `Project.ExtendPowerStripes` (`librelane_plugin_sram_pdn.py` and `odb_stripes.py` in the repository root), run right after `OpenROAD.GeneratePDN`: it draws each macro's VPWR and VGND pin columns as full-height tile stripes, so a stripe runs straight over every macro power pin, and with `EXTEND_STRIPES_SRAM_ARRAY_EVERY_OTHER` it adds a stripe pair on every other free position over the bit-cell arrays.
- `PDN_MACRO_CONNECTIONS` in `src/config.json` connects the macro pins `VDD!` and `VDDARRAY!` to VPWR and `VSS!` to VGND.
- Magic DRC is switched off for the macro (as in the example); the KLayout DRC of the Tiny Tapeout precheck covers it.

### Issue PD1: an I/O pad cell inside the core

The first flow run with the macros failed at global placement: synthesis had used an I/O pad cell (`sg13cmos5l_IOPadOut16mA`) as a buffer inside the core, and a pad cell has no legal place in the core rows. The fix is our own `src/synth_exclude.cells` and `src/pnr_exclude.cells` (the PDK's lists plus every I/O library cell), named in `src/config.json`. See 13 Issue log, PD1.

### Risk and fallback

The macro power scheme follows a published example, but it is **not yet silicon-proven**: no chip with this exact SRAM power arrangement has come back from fabrication yet. The flow has so far shown that placement, clock tree, timing repair and global routing complete with the four macros (14 PPA and physical design, place-and-route journal); a complete run including detailed routing and the precheck is still to come. If the macros fail in the flow or are judged too risky, defining `PEMU_IMEM_FLOPS` switches to the flip-flop memory with identical timing: the engine and the host see the same one-clock read either way, so no other RTL changes. (The regression runs use the macro model; a full regression with the fallback should be repeated before it is ever used.)

## How it was verified

- **Engine bench** (`tb/03_engine`): the bench's program memory is a real `pemu_imem` with the IHP behavioural SRAM model. Every test, including the random one, compares the engine with the reference model every clock, so a wrong fetch-ahead address would show as a wrong PC or wrong state within a clock. The waveform above is from this bench.
- **Host interface bench** (`tb/04_host_spi`, `test_imem`): 256 words written and read back over all four engine regions, with synchronous-read timing like the SRAM.
- **Chip bench** (`tb/05_chip`, `test_imem`): all four macros written and read back through the real pins; then engine 2 is enabled, a write to its memory must set HOST_ERR, and a read-back after stopping it must show the memory unchanged. `test_four_engines_random` loads different random programs into the four memories and runs all four engines against four reference models.
- **Lesson T10** (13 Issue log): after the move to SRAM, a system test reloaded a running engine; the chip correctly refused and the test's HOST_ERR check caught it. The host driver now stops an engine before loading it.
