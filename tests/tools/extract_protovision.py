#!/usr/bin/env python
"""Regenerate or verify the extracted Metal Dust intro (tests/src/protovision64.asm).

    extract_protovision.py gen    IMAGE           -> labelled 64tass source for $080A-$0EFF on stdout
    extract_protovision.py verify IMAGE PRG       -> exit 0 if the PRG's $080A-$0EFF and its data
                                                     blocks match IMAGE byte for byte

IMAGE is a 64 KB bank-0 RAM image (file offset == C64 address) captured with the
intro resident: temp/reference/2026-09-10-metaldust-intro/ram0-frozen-intro.bin.

The generator is a recursive-descent 6502 disassembler seeded at the intro's
entry ($080A), its stale RAM IRQ vector ($0983) and both raster IRQ handlers
($0A79, $0AF0).  Bytes it never reaches are emitted as .byte, so the result
reproduces the image exactly whatever it decided was code.  A branch that lands
inside an instruction (the self-modifying BPL into the timing sled does this)
makes that instruction .byte too, so its label exists.  Absolute-mode operands
below $100 are forced with @w so 64tass cannot shorten them to zero page.
"""
import sys

LO, HI = 0x0800, 0x0F00
ENTRY = 0x080A
SEEDS = [0x080A, 0x0983, 0x0A79, 0x0AF0]

TAB = """
00 BRK imp;01 ORA izx;05 ORA zp;06 ASL zp;08 PHP imp;09 ORA imm;0A ASL acc;0D ORA abs;0E ASL abs;10 BPL rel;11 ORA izy;15 ORA zpx;16 ASL zpx;18 CLC imp;19 ORA aby;1D ORA abx;1E ASL abx;
20 JSR abs;21 AND izx;24 BIT zp;25 AND zp;26 ROL zp;28 PLP imp;29 AND imm;2A ROL acc;2C BIT abs;2D AND abs;2E ROL abs;30 BMI rel;31 AND izy;35 AND zpx;36 ROL zpx;38 SEC imp;39 AND aby;3D AND abx;3E ROL abx;
40 RTI imp;41 EOR izx;45 EOR zp;46 LSR zp;48 PHA imp;49 EOR imm;4A LSR acc;4C JMP abs;4D EOR abs;4E LSR abs;50 BVC rel;51 EOR izy;55 EOR zpx;56 LSR zpx;58 CLI imp;59 EOR aby;5D EOR abx;5E LSR abx;
60 RTS imp;61 ADC izx;65 ADC zp;66 ROR zp;68 PLA imp;69 ADC imm;6A ROR acc;6C JMP ind;6D ADC abs;6E ROR abs;70 BVS rel;71 ADC izy;75 ADC zpx;76 ROR zpx;78 SEI imp;79 ADC aby;7D ADC abx;7E ROR abx;
81 STA izx;84 STY zp;85 STA zp;86 STX zp;88 DEY imp;8A TXA imp;8C STY abs;8D STA abs;8E STX abs;90 BCC rel;91 STA izy;94 STY zpx;95 STA zpx;96 STX zpy;98 TYA imp;99 STA aby;9A TXS imp;9D STA abx;
A0 LDY imm;A1 LDA izx;A2 LDX imm;A4 LDY zp;A5 LDA zp;A6 LDX zp;A8 TAY imp;A9 LDA imm;AA TAX imp;AC LDY abs;AD LDA abs;AE LDX abs;B0 BCS rel;B1 LDA izy;B4 LDY zpx;B5 LDA zpx;B6 LDX zpy;B8 CLV imp;B9 LDA aby;BA TSX imp;BC LDY abx;BD LDA abx;BE LDX aby;
C0 CPY imm;C1 CMP izx;C4 CPY zp;C5 CMP zp;C6 DEC zp;C8 INY imp;C9 CMP imm;CA DEX imp;CC CPY abs;CD CMP abs;CE DEC abs;D0 BNE rel;D1 CMP izy;D5 CMP zpx;D6 DEC zpx;D8 CLD imp;D9 CMP aby;DD CMP abx;DE DEC abx;
E0 CPX imm;E1 SBC izx;E4 CPX zp;E5 SBC zp;E6 INC zp;E8 INX imp;E9 SBC imm;EA NOP imp;EC CPX abs;ED SBC abs;EE INC abs;F0 BEQ rel;F1 SBC izy;F5 SBC zpx;F6 INC zpx;F8 SED imp;F9 SBC aby;FD SBC abx;FE INC abx;
"""
T = {}
for e in TAB.replace("\n", ";").split(";"):
    e = e.strip()
    if e:
        o, m, mode = e.split()
        T[int(o, 16)] = (m, mode)
LEN = {"imp": 1, "acc": 1, "imm": 2, "zp": 2, "zpx": 2, "zpy": 2, "izx": 2, "izy": 2,
       "rel": 2, "abs": 3, "abx": 3, "aby": 3, "ind": 3}
ENDS = {0x60, 0x40, 0x4C, 0x6C, 0x00}

NAME = {0x01: "PORT01", 0xFA: "PTRLO", 0xFB: "PTRHI", 0x2D: "VARTAB", 0x2E: "VARTAB1"}
HW = {0xD011: "D011", 0xD012: "D012", 0xD015: "D015", 0xD016: "D016", 0xD017: "D017",
      0xD018: "D018", 0xD019: "D019", 0xD01A: "D01A", 0xD01B: "D01B", 0xD01C: "D01C",
      0xD01D: "D01D", 0xD020: "D020", 0xD021: "D021", 0xD030: "D030",
      0xD07A: "SCPU_NORMAL", 0xD07B: "SCPU_TURBO", 0xDC00: "CIA1_PA", 0xDC04: "CIA1_TALO",
      0xDC05: "CIA1_TAHI", 0xDC0D: "CIA1_ICR", 0xDC0E: "CIA1_CRA", 0xDD00: "CIA2_PA"}

# Data blocks the .asm pulls in with .binary: (address, length)
DATA_BLOCKS = [(0x1000, 0x1000), (0x2800, 0x0100), (0x3000, 0x1000), (0x4000, 0x2000)]


def valid(a):
    return LO <= a < HI


def trace(img):
    code, targets, stack = set(), set(s for s in SEEDS if valid(s)), list(SEEDS)
    while stack:
        a = stack.pop()
        while valid(a) and a not in code:
            op = img[a]
            if op not in T:
                break
            mn, mode = T[op]
            ln = LEN[mode]
            for i in range(ln):
                code.add(a + i)
            if mode == "rel":
                t = (a + 2 + ((img[a + 1] ^ 0x80) - 0x80)) & 0xFFFF
                if valid(t):
                    targets.add(t)
                    stack.append(t)
            elif mn in ("JMP", "JSR") and mode == "abs":
                t = img[a + 1] | (img[a + 2] << 8)
                if valid(t):
                    targets.add(t)
                    stack.append(t)
                if mn == "JSR" and valid(a + 3):
                    a += 3
                    continue
                break
            if op in ENDS:
                break
            a += ln
    return code, targets


def gen(img):
    code, targets = trace(img)

    def sym(v, fa=False):
        if v in HW:
            return HW[v]
        if not fa and v in NAME:
            return NAME[v]
        if valid(v) and v in targets:
            return "L%04X" % v
        return ("$%04X" % v) if (fa or v > 0xFF) else ("$%02X" % v)

    def opd(a, mode):
        b1 = img[a + 1]
        w = b1 | (img[a + 2] << 8)
        return {
            "imm": lambda: "#$%02X" % b1, "acc": lambda: "a",
            "zp": lambda: sym(b1), "zpx": lambda: sym(b1) + ",x", "zpy": lambda: sym(b1) + ",y",
            "izx": lambda: "(" + sym(b1) + ",x)", "izy": lambda: "(" + sym(b1) + "),y",
            "rel": lambda: "L%04X" % ((a + 2 + ((b1 ^ 0x80) - 0x80)) & 0xFFFF),
            "abs": lambda: sym(w, True), "abx": lambda: sym(w, True) + ",x",
            "aby": lambda: sym(w, True) + ",y", "ind": lambda: "(" + sym(w, True) + ")",
        }.get(mode, lambda: "")()

    out, a = [], ENTRY
    while a < HI:
        lbl = ("L%04X:" % a) if a in targets else ""
        if a in code and img[a] in T:
            mn, mode = T[img[a]]
            ln = LEN[mode]
            if any((a + i) in targets for i in range(1, ln)):
                for i in range(ln):
                    l = ("L%04X:" % (a + i)) if (a + i) in targets else ""
                    out.append("%-9s.byte $%02X" % (l, img[a + i]))
                a += ln
                continue
            oper = opd(a, mode)
            if mode in ("abs", "abx", "aby") and (img[a + 1] | (img[a + 2] << 8)) < 0x100:
                oper = "@w " + oper
            out.append("%-9s%-5s %s" % (lbl, mn.lower(), oper))
            a += ln
        else:
            run = [a]
            a += 1
            while a < HI and a not in code and a not in targets:
                run.append(a)
                a += 1
            for i in range(0, len(run), 8):
                ch = run[i:i + 8]
                l = ("L%04X:" % ch[0]) if ch[0] in targets else ""
                out.append(("%-9s" % l) + ".byte " + ", ".join("$%02X" % img[x] for x in ch))
    return "\n".join(out) + "\n"


def verify(img, prg):
    load = prg[0] | (prg[1] << 8)
    mem = prg[2:]

    def slice_of(addr, length):
        off = addr - load
        return mem[off:off + length] if 0 <= off and off + length <= len(mem) else None

    ok = True
    got = slice_of(ENTRY, HI - ENTRY)
    want = img[ENTRY:HI]
    if got != want:
        ok = False
        bad = [i for i in range(min(len(got or b""), len(want))) if got[i] != want[i]]
        print("protovision64: code $%04X-$%04X DIFFERS from image (%d bytes, first at $%04X)"
              % (ENTRY, HI - 1, len(bad), ENTRY + bad[0] if bad else 0))
    for addr, length in DATA_BLOCKS:
        if slice_of(addr, length) != img[addr:addr + length]:
            ok = False
            print("protovision64: data $%04X+%04X DIFFERS from image" % (addr, length))
    print("protovision64: %s (load $%04X, %d bytes)" % ("byte-exact to image" if ok else "MISMATCH", load, len(mem)))
    return ok


def main(argv):
    if len(argv) >= 3 and argv[1] == "gen":
        sys.stdout.write(gen(open(argv[2], "rb").read()))
        return 0
    if len(argv) >= 4 and argv[1] == "verify":
        return 0 if verify(open(argv[2], "rb").read(), open(argv[3], "rb").read()) else 1
    sys.stderr.write(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
