# How to write a PEMU teaching document (read fully before writing)

Audience: a reader who knows basic digital logic (gates, flip-flops, a clock) but has never seen this chip, a GPU, or a protocol engine. Judges of the Jane Street protocol emulator ASIC competition will also read these, and the write-up is weighted heavily: it must be **easy to read** and must clearly explain **new techniques**.

Every document teaches. For every block or topic answer, in this order:
1. **What** it is and what it is for, in plain words, with a real example ("a UART byte leaves pin uo[1] like this...").
2. **Where** it sits: a block diagram showing its inputs and outputs and the blocks on the other end (use the `pins` and `hflow` figures).
3. **How** it works inside: block diagram, then the circuit for the interesting parts (flip-flops, muxes, gates, shift registers) with `schemdraw`, then a state machine if any (`flow`), then a waveform (`wave`) taken from a real simulation log.
4. **Why** it is built this way: the alternatives considered, what each would cost or break, and the measured evidence (area numbers, test results). Name the alternatives.
5. **How it was verified**: which bench and tests check it, what they compare against, the planted bugs that prove the checks work.

Writing rules:
- Plain, simple English. Short sentences. Define every term the first time (FIFO, side-set, NRZI...).
- Be exactly correct. Read the RTL (`src/*.v`), the reference model (`sw/pemu/iss.py`), the programs (`sw/examples/*.pasm`) and the logs (`tb/*/logs/`) before writing. Never invent a signal name, number, latency or result. If unsure, describe qualitatively.
- No personal names. The project is by "the PEMU team". No emoji. No HTML.
- Each document starts with `# NN Title` (one top-level heading), then `##` sections and `###` subsections.
- A blank line is required before every list, table, code fence and figure fence.
- In table cells, never use a raw `|`; write code in backticks.
- Do not use raw `<` or `>` in prose outside backticks.
- Do not repeat what another document teaches: point to it by its number and title (for example "see 06 Line coder").

## Figure fences (the builder turns them into drawings)

### Block with pins (inputs left, outputs right)

```pins
block: Name | file · key facts
in: signal_a, signal_b | block on the other end | what it means
out: signal_c | block on the other end | what it means
```

### Horizontal flow (max 5 boxes per line; continue on the next line)

```hflow
Box A | subtitle -label-> Box B | subtitle -label-> Box C | subtitle | you
```

Arrows are ` -label-> ` with spaces around. Never put `->` or `-` followed by `>` inside box text. `| you` highlights a box.

### Vertical flow / state machine

```flow
box: STATE A | what happens | hw
arrow: condition
box: STATE B | what happens
row: Box 1 | sub ;; Box 2 | sub ;; Box 3 | sub
back: note for loops
```

Kinds: hw (orange), ok (green), bad (red), you (dark blue).

### Tree (hierarchy)

```tree
root | note | root
  child | note | comp
    leaf | note | obj
```

### Waveform (every row the same number of characters; 8 to 30 cycles)

```wave
clk    | pppppppppppp
valid  | 011110000000
data   | x====xxxxxxx | D0 D1 D2 D3
```

Characters: 0, 1, x (unknown), `=` a value (labels from the third column, space separated, at most 6 characters each), `.` extend the previous segment, `p` (whole row) a clock. Before each waveform, say in one sentence what happens in which cycle (cycles numbered from 0). Take waveforms from the real logs in `tb/*/logs/*_wave.txt` (rows are clock cycles, columns are signals) and say which log and which cycles.

### Circuit schematic (schemdraw 0.23 Python code that draws on `d`)

```schemdraw
d += elm.Line().right(1.2).label('pin', 'left')
d += (f1 := elm.DFlipFlop(anchor='D').label('flop 1', 'top'))
d += elm.Line().at(f1.Q).right(1.2)
d += (f2 := elm.DFlipFlop(anchor='D').label('flop 2', 'top'))
d += elm.Line().at(f2.Q).right(1.2).label('out', 'right')
```

Available: `elm` (schemdraw.elements: Line, Dot, DFlipFlop, Ic, Mux via elm.Multiplexer, Arrow, ...) and `logic` (schemdraw.logic: And, Or, Xor, Not, Nand, Nor, Buf). Keep circuits small (at most about 15 elements) and always give gates a direction (`.right()`), anchors and labels. Draw the essential structure (for example one bit of a CRC shift register, the NRZI toggle flop, the synchroniser), not the whole netlist. Test every schematic by building the PDF.

## Build and check

```bash
cd ~/Documents/GIT/protocol_emulator_asic/docs
~/.local/bin/uv run --no-project --with markdown --with pygments --with schemdraw --with matplotlib \
    python tools/build_docs.py --modules-only NN_name
# overlap check (must print "overlaps 0")
~/.local/bin/uv run --no-project --with pymupdf python \
    <tmp> NN_name.pdf
```

Then render one or two pages that contain figures to PNG (pymupdf `page.get_pixmap(dpi=80).save(...)` into the scratchpad) and look at them: no overlapping letters, diagrams readable.
