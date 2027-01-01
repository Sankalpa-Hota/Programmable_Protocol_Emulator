"""PEMU assembler.

Source syntax (one instruction per line, ';' or '#' start a comment):

    .program uart_tx          name of the program
    .side_set 1               number of side-set bits (0-3) taken from the delay field
    .define BITS 7            named constant
    .origin 0                 load address (default 0)
    .data                     go on at word 192, where mem seek 0 own points
    .word 0xB001              a data word at this place (read it with mem ... own)
    .wrap_target              loop start used by .wrap
    .wrap                     after the previous instruction, continue at .wrap_target

    label:
        pull block        side 1      ; side-set value after 'side'
        ldi x, BITS
    bit:
        out pins, 1   side 0 [6]      ; [n] = extra delay ticks
        jmp x-- bit

Mnemonics (see docs/src/02_instruction_set.md):
    jmp [cond,] target       cond: !x x-- !y y-- x!=y pin !osre
                                   c !c (flag) !pin txempty rxfull !isr (ISR has no bits)
                             a jump with a condition stays in its 64-word page; one without reaches all 256 words
    call target              jump, and keep the address of the next instruction (one level)
    ret                      jump to the address kept by call
    add|sub|and|or|xor|cmp|shr|tst  x|y, value
                             value: 0..15 or a source of mov. cmp sets only the flag. shr: x|y = value >> 1.
                             flag: carry (add), borrow = less than (sub, cmp), bit shifted out (shr), any bit in common (tst)
    wait pol src idx         src: pin inpin irq edge
    in src, n                src: pins x y null timer crc isr osr      n = 1..16
    out dst, n               dst: pins x y null pindirs pc isr crc     n = 1..16
    push [iffull] [block|noblock]
    pull [ifempty] [block|noblock]
    mov dst, [~|::|%]src     dst: pins x y crc pindirs pc isr osr  (%isr / %osr read the shift counters; src irq: the 8 flags)
    irq set|clear|wait n
    set dst, value           dst: pins x y event pindirs, value 0..63 (set event, 1 re-arms the event vector)
    set tick, div|rise|fall|both   where ticks come from: the divider, or the edges of JMP_PIN
    ldi x|y, value           value 0..255
    mem read|write|tell      packet buffer in the partner engine's memory (read: OSR = word, write: word = ISR,
    mem seek n|x               tell: X = pointer; read and write step the pointer), n = 0..63
    mem read|write|seek own  the engine's own memory instead (seek n own: word 192 + n)
    mark
    nop

assemble(text) returns a Program with .words (list of 16-bit ints) and .config.
Command line: python -m pemu.asm file.pasm  prints the words in hex.
"""
import re
import sys

OPS = {"jmp": 0, "wait": 1, "in": 2, "out": 3, "pp": 4, "mov": 5, "irq": 6, "set": 7, "ldi": 8, "mark": 9, "nop": 10, "mem": 11, "far": 12, "alu": 13, "jx": 14}
JMP_COND = {"": 0, "!x": 1, "x--": 2, "!y": 3, "y--": 4, "x!=y": 5, "pin": 6, "!osre": 7}
JX_COND = {"c": 1, "!c": 2, "!pin": 3, "txempty": 4, "rxfull": 5, "!isr": 6}
ALU_OP = {"add": 0, "sub": 1, "and": 2, "or": 3, "xor": 4, "cmp": 5, "shr": 6, "tst": 7}
TICK_SRC = {"div": 0, "rise": 1, "fall": 2, "both": 3}
WAIT_SRC = {"pin": 0, "inpin": 1, "irq": 2, "edge": 3}
IN_SRC = {"pins": 0, "x": 1, "y": 2, "null": 3, "timer": 4, "crc": 5, "isr": 6, "osr": 7}
OUT_DST = {"pins": 0, "x": 1, "y": 2, "null": 3, "pindirs": 4, "pc": 5, "isr": 6, "crc": 7}
MOV_DST = {"pins": 0, "x": 1, "y": 2, "crc": 3, "pindirs": 4, "pc": 5, "isr": 6, "osr": 7}
MOV_SRC = IN_SRC
SET_DST = {"pins": 0, "x": 1, "y": 2, "event": 3, "pindirs": 4, "tick": 5}
IRQ_MODE = {"set": 0, "clear": 1, "wait": 2}
MEM_MODE = {"read": 0, "write": 1, "seek": 2, "tell": 3}


class AsmError(Exception):
    pass


class Program:
    def __init__(self, name, words, origin, wrap_bottom, wrap_top, side_count, labels, lines):
        self.name = name
        self.words = words
        self.origin = origin
        self.wrap_bottom = wrap_bottom
        self.wrap_top = wrap_top
        self.side_count = side_count
        self.labels = labels
        self.lines = lines          # source line of each word, for listings

    def listing(self):
        out = []
        for k, (w, src) in enumerate(zip(self.words, self.lines)):
            out.append("%02d  %04x   %s" % (self.origin + k, w, src))
        return "\n".join(out)


def _num(tok, defines, labels=None):
    tok = tok.strip()
    if labels is not None and tok in labels:
        return labels[tok]
    if tok in defines:
        return defines[tok]
    try:
        return int(tok, 0)
    except ValueError:
        raise AsmError("bad number or unknown name '%s'" % tok)


def _need(val, lo, hi, what):
    if not lo <= val <= hi:
        raise AsmError("%s %d out of range %d..%d" % (what, val, lo, hi))
    return val


def assemble(text, origin=None):
    defines = {}
    labels = {}
    name = "program"
    side_count = 0
    org = 0
    body = []          # (source text, mnemonic, operands, side, delay)
    wrap_target = None
    wrap_after = None

    # pass 1: directives, labels, instruction list
    for raw in text.splitlines():
        line = re.split(r"[;#]", raw, 1)[0].strip()
        if not line:
            continue
        while True:
            m = re.match(r"^([A-Za-z_]\w*):\s*(.*)$", line)
            if not m:
                break
            if m.group(1) in labels:
                raise AsmError("label %s defined twice" % m.group(1))
            labels[m.group(1)] = len(body)
            line = m.group(2).strip()
        if not line:
            continue
        if line.startswith("."):
            parts = line.split()
            d = parts[0]
            if d == ".program":
                name = parts[1]
            elif d == ".side_set":
                side_count = _need(_num(parts[1], defines), 0, 3, "side_set")
            elif d == ".define":
                defines[parts[1]] = _num(parts[2], defines)
            elif d == ".word":
                body.append((raw.strip(), d, [parts[1]], None, 0))
            elif d == ".data":
                body += [("", ".word", ["0"], None, 0)] * (192 - org - len(body))
            elif d == ".origin":
                org = _need(_num(parts[1], defines), 0, 255, "origin")
            elif d == ".wrap_target":
                wrap_target = len(body)
            elif d == ".wrap":
                wrap_after = len(body) - 1
            else:
                raise AsmError("unknown directive " + d)
            continue
        delay = 0
        m = re.search(r"\[\s*([^\]]+)\]\s*$", line)
        if m:
            delay = _num(m.group(1), defines)
            line = line[:m.start()].strip()
        side = None
        m = re.search(r"\bside\s+(\S+)\s*$", line)
        if m:
            side = _num(m.group(1), defines)
            line = line[:m.start()].strip()
        mn, _, rest = line.partition(" ")
        ops = [o.strip() for o in rest.split(",")] if rest.strip() else []
        body.append((raw.strip(), mn.lower(), ops, side, delay))

    if origin is not None:
        org = origin
    if org + len(body) > 256:
        raise AsmError("program does not fit in 256 words")
    abs_labels = {k: v + org for k, v in labels.items()}

    words = []
    for k, (src, mn, ops, side, delay) in enumerate(body):
        try:
            words.append(_encode(mn, ops, side, delay, side_count, defines, abs_labels, org + k))
        except AsmError as e:
            raise AsmError("%s  (in: %s)" % (e, src))

    wrap_bottom = org + (wrap_target if wrap_target is not None else 0)
    wrap_top = org + (wrap_after if wrap_after is not None else len(body) - 1)
    return Program(name, words, org, wrap_bottom, wrap_top, side_count, abs_labels, [b[0] for b in body])


def _encode(mn, ops, side, delay, side_count, defines, labels, pc=0):
    if mn == ".word":
        return _need(_num(ops[0], defines, labels), 0, 0xFFFF, "word")
    dly_bits = 3 - side_count
    _need(delay, 0, (1 << dly_bits) - 1, "delay")
    ds = delay
    if side is not None:
        if side_count == 0:
            raise AsmError("side-set used but .side_set is 0")
        _need(side, 0, (1 << side_count) - 1, "side value")
        ds |= side << dly_bits
    elif side_count:
        raise AsmError("every instruction needs 'side' when .side_set is used")

    def word(op, arg):
        return (op << 12) | (ds << 9) | (arg & 0x1FF)

    if mn == "jmp":
        if len(ops) == 1 and len(ops[0].split()) == 2:
            cond, tgt = ops[0].split()[0].lower(), ops[0].split()[1]
        elif len(ops) == 1:
            cond, tgt = "", ops[0]
        elif len(ops) == 2:
            cond, tgt = ops[0].replace(" ", "").lower(), ops[1]
        else:
            raise AsmError("jmp takes [cond,] target")
        if cond not in JMP_COND and cond not in JX_COND:
            raise AsmError("bad jmp condition " + cond)
        t = _need(_num(tgt, defines, labels), 0, 255, "jump target")
        if t >> 6 != pc >> 6:
            if cond:
                raise AsmError("jump with a condition from word %d to %d leaves its 64-word page" % (pc, t))
            return word(OPS["far"], t)
        if cond in JX_COND:
            return word(OPS["jx"], (JX_COND[cond] << 6) | (t & 63))
        return word(OPS["jmp"], (JMP_COND[cond] << 6) | (t & 63))

    if mn == "call":
        if len(ops) != 1:
            raise AsmError("call target")
        return word(OPS["far"], 0x100 | _need(_num(ops[0], defines, labels), 0, 255, "call target"))

    if mn == "ret":
        return word(OPS["jx"], 0)

    if mn in ALU_OP:
        if len(ops) != 2 or ops[0].lower() not in ("x", "y"):
            raise AsmError("%s x|y, value" % mn)
        a = (ALU_OP[mn] << 6) | ((ops[0].lower() == "y") << 5)
        if ops[1].lower() in MOV_SRC:
            return word(OPS["alu"], a | MOV_SRC[ops[1].lower()])
        return word(OPS["alu"], a | 16 | _need(_num(ops[1], defines), 0, 15, "operand"))

    if mn == "wait":
        p = (ops[0] if ops else "").split()
        if len(p) != 3 or p[1] not in WAIT_SRC:
            raise AsmError("wait pol src idx")
        pol = _need(_num(p[0], defines), 0, 1, "polarity")
        idx = _need(_num(p[2], defines), 0, 15, "wait index")
        if p[1] == "irq":
            _need(idx, 0, 7, "irq index")
        return word(OPS["wait"], (pol << 8) | (WAIT_SRC[p[1]] << 6) | idx)

    if mn in ("in", "out"):
        table = IN_SRC if mn == "in" else OUT_DST
        if len(ops) != 2 or ops[0].lower() not in table:
            raise AsmError("%s needs a valid %s and a bit count" % (mn, "source" if mn == "in" else "destination"))
        n = _need(_num(ops[1], defines), 1, 16, "bit count")
        return word(OPS[mn], (table[ops[0].lower()] << 6) | (n - 1))

    if mn in ("push", "pull"):
        flags = " ".join(ops).lower().split()
        cond = 0
        block = 1
        for f in flags:
            if f in ("iffull", "ifempty"):
                if (f == "iffull") != (mn == "push"):
                    raise AsmError(f + " does not apply to " + mn)
                cond = 1
            elif f == "block":
                block = 1
            elif f == "noblock":
                block = 0
            else:
                raise AsmError("bad %s option %s" % (mn, f))
        return word(OPS["pp"], ((1 if mn == "pull" else 0) << 8) | (cond << 7) | (block << 6))

    if mn == "mov":
        if len(ops) != 2 or ops[0].lower() not in MOV_DST:
            raise AsmError("mov dst, src")
        s = ops[1].replace(" ", "").lower()
        op = 0
        if s == "irq":
            s = "%null"                     # the eight shared flags
        if s.startswith("~") or s.startswith("!"):
            op, s = 1, s[1:]
        elif s.startswith("%"):
            op, s = 3, s[1:]                # %isr / %osr: number of bits in ISR / shifted out of OSR
        elif s.startswith("::"):
            op, s = 2, s[2:]
        if s not in MOV_SRC:
            raise AsmError("bad mov source " + s)
        return word(OPS["mov"], (MOV_DST[ops[0].lower()] << 6) | (op << 4) | MOV_SRC[s])

    if mn == "irq":
        p = (ops[0] if ops else "").split()
        if len(p) != 2 or p[0] not in IRQ_MODE:
            raise AsmError("irq set|clear|wait n")
        return word(OPS["irq"], (IRQ_MODE[p[0]] << 6) | _need(_num(p[1], defines), 0, 7, "irq flag"))

    if mn == "set":
        if len(ops) != 2 or ops[0].lower() not in SET_DST:
            raise AsmError("set dst, value")
        if ops[0].lower() == "tick":
            if ops[1].lower() not in TICK_SRC:
                raise AsmError("set tick, div|rise|fall|both")
            return word(OPS["set"], (SET_DST["tick"] << 6) | TICK_SRC[ops[1].lower()])
        return word(OPS["set"], (SET_DST[ops[0].lower()] << 6) | _need(_num(ops[1], defines), 0, 63, "set value"))

    if mn == "ldi":
        if len(ops) != 2 or ops[0].lower() not in ("x", "y"):
            raise AsmError("ldi x|y, value")
        return word(OPS["ldi"], ((1 if ops[0].lower() == "y" else 0) << 8) | _need(_num(ops[1], defines), 0, 255, "ldi value"))

    if mn == "mem":
        p = (ops[0] if ops else "").lower().split()
        own = 0x100 if p and p[-1] == "own" else 0
        if own:
            p = p[:-1]
        if not p or p[0] not in MEM_MODE or (len(p) == 2) != (p[0] == "seek") or len(p) > 2 or (own and p[0] == "tell"):
            raise AsmError("mem read|write|seek n|seek x [own], or mem tell")
        if p[0] == "seek" and p[1] == "x":
            return word(OPS["mem"], own | (MEM_MODE["tell"] << 6) | 1)
        n = _need(_num(p[1], {k.lower(): v for k, v in defines.items()}), 0, 63, "mem seek address") if len(p) == 2 else 0
        return word(OPS["mem"], own | (MEM_MODE[p[0]] << 6) | n)

    if mn == "mark":
        return word(OPS["mark"], 0)

    if mn == "nop":
        return word(OPS["nop"], 0)

    raise AsmError("unknown instruction " + mn)


def main():
    if len(sys.argv) != 2:
        print("usage: python -m pemu.asm file.pasm")
        sys.exit(1)
    prog = assemble(open(sys.argv[1]).read())
    print("; %s  origin %d  wrap %d..%d  side_set %d" % (prog.name, prog.origin, prog.wrap_bottom, prog.wrap_top, prog.side_count))
    print(prog.listing())


if __name__ == "__main__":
    main()
