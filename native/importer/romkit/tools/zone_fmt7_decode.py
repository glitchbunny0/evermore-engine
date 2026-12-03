"""Format-seven map decoder subset from soe-re e9b8b4d.

The importer supplies memory and a gated stream; no file reads or check harness.
"""
import struct

MASK16 = 0xFFFF

# 5-bit dispatch: (nibble, payload) -> handler class, transcribed from
# the 64-byte table $A08C-$A0CB (rom-loci-r1.txt: table-slots,
# nibble-map, table-group lines).
NIBBLE_CLASS = {}
for _n in (0, 1):
    NIBBLE_CLASS[(_n, 0)] = "dp12+2"
    NIBBLE_CLASS[(_n, 1)] = "dp12+2"
NIBBLE_CLASS[(2, 0)] = "dp26+4"
NIBBLE_CLASS[(2, 1)] = "dp12+6"
NIBBLE_CLASS[(3, 0)] = "cursor"
NIBBLE_CLASS[(3, 1)] = "cursor"
for _n in (4, 5, 6, 7):
    NIBBLE_CLASS[(_n, 0)] = "index"
    NIBBLE_CLASS[(_n, 1)] = "index"
for _n in range(8, 16):
    NIBBLE_CLASS[(_n, 0)] = "dp26"
    NIBBLE_CLASS[(_n, 1)] = "dp26"


class Halt(Exception):
    pass


def w16(x):
    return x & MASK16


def rom_bank_read(rom, bank, off, n):
    """HiROM window: file = (bank & 0x3F)*0x10000 + off."""
    base = (bank & 0x3F) * 0x10000
    return rom[base + off:base + off + n]


class Fmt7:
    """Transcription of $8C:9EFA (repair round 1).

    Init parameters (repair finding: the capture's final_dp is the
    POST-run state; the init loads dp0e/dp0c from [$0FC6] BEFORE the
    run and cursor-class tokens advance them, so the pre-call cell
    value p0e_init is an independent input — the call-3 capture is
    consistent only with p0e_init + cursor_tokens == final p0e):
      p0e_init — value of [$0FC6] at entry (dp0e, dp0c = base+8*p0e,
                 one-hot dp10/dp14 derived from it)
      y_init   — raw Y counter of the identity init ([$0FAC]<<3); the
                 loop writes y_init+1 eight-byte groups with the exact
                 ADC-carry law (CLC outside the branch target $9F1C)
    mutate: None, ('swap', classA, classB) — exchange two dispatch
    classes (C4 control) — or ('no-onehot',) — freeze the one-hot walk
    (C5 control)."""

    def __init__(self, mem, stream, base, bound, y_init, p0e_init,
                 mutate=None):
        self.mem = mem
        self.s = stream
        self.dp06 = base
        self.dp26 = base
        self.dp12 = base
        self.dp0E = p0e_init
        self.dp0C = w16((p0e_init << 3) + base)
        self.dp10 = 1
        self.dp14 = 0
        v = p0e_init
        while v:
            self.dp10 = w16(self.dp10 << 1)
            self.dp14 += 1
            v >>= 1
        self.dp0A = 0
        self.Y = 0
        self.dp2E = bound
        self.y_init = y_init
        self.p0e_init = p0e_init
        self.mutate = mutate
        self.pos = 0
        self.steps = 0
        self.classes = {}
        self.staged = 0
        self.exits = 0
        # ---- identity init $9EFA-$9F2D ------------------------------
        A = base
        X = base
        C = 0
        for _ in range(y_init + 1):
            for j in range(4):
                mem[w16(X + 2 * j)] = A & 0xFF
                mem[w16(X + 2 * j + 1)] = (A >> 8) & 0xFF
            t = A + 8 + C              # ADC #$0008; CLC at $9F1B is not
            A = t & MASK16             # re-executed (BPL target $9F1C)
            C = t >> 16
            X = A

    # ---- nibble reader $9F72 + stub table $A0F0 --------------------
    def reader(self):
        if self.dp0A >= 8:
            self.dp0A &= 7
            self.pos += 1
        s = self.s
        w = s[self.pos] | (s[self.pos + 1] << 8)
        w = w16((w << 8) | (w >> 8))                # XBA
        return w16(w << self.dp0A)                  # ASL x dp0A

    def run(self, max_steps=2_000_000):
        mem = self.mem
        while True:
            self.steps += 1
            if self.steps > max_steps:
                raise Halt("step limit")
            if self.Y == self.dp06:                 # $9F5F CPY $06/BEQ
                self.exits += 1
                return                              # PLB/RTL $9F70
            s = self.reader()                       # JSR $9F72
            v = (s >> 11) & 0x1F                    # XBA AND #$00F8 LSR LSR
            n, p = v >> 1, v & 1
            cls = NIBBLE_CLASS[(n, p)]
            self.classes[cls] = self.classes.get(cls, 0) + 1
            if self.mutate and self.mutate[0] == "swap":
                if cls == self.mutate[1]:
                    cls = self.mutate[2]
                elif cls == self.mutate[2]:
                    cls = self.mutate[1]
            A = 0
            if cls == "dp12+2":                     # $9FF7
                self.dp0A += 3
                X = self.dp12
                A = mem[w16(X + 2)] | (mem[w16(X + 3)] << 8)
            elif cls == "dp26+4":                   # $A00A
                self.dp0A += 5
                X = self.dp26
                A = mem[w16(X + 4)] | (mem[w16(X + 5)] << 8)
            elif cls == "dp12+6":                   # $A01D
                self.dp0A += 5
                X = self.dp12
                A = mem[w16(X + 6)] | (mem[w16(X + 7)] << 8)
            elif cls == "cursor":                   # $9FC5
                self.dp0A += 4
                A = self.dp0C
                self.dp0C = w16(self.dp0C + 8)
                self.dp0E = w16(self.dp0E + 1)
                if not (self.mutate and self.mutate[0] == "no-onehot"):
                    if self.dp0E & self.dp10:
                        self.dp10 = w16(self.dp10 << 1)
                        self.dp14 += 1
            elif cls == "index":                    # $A030
                self.dp0A += 2
                if self.dp0A >= 8:                  # wrap inside JSR reader
                    self.dp0A &= 7
                    self.pos += 1
                hi = (self.reader() >> 8) & 0xFF
                if self.dp14 < 9:                   # $A043 branch
                    self.dp0A += self.dp14
                    idx = hi >> (8 - self.dp14)     # LSR stubs: RIGHT
                else:                               # $A055 branch
                    self.dp0A = w16(self.dp0A + 8)
                    if self.dp0A >= 8:
                        self.dp0A &= 7
                        self.pos += 1
                    lo = (self.reader() >> 8) & 0xFF
                    win16 = w16((hi << 8) | lo)
                    self.dp0A = w16(self.dp0A + (self.dp14 - 8))
                    idx = win16 >> (16 - self.dp14)
                carry = (idx >> 13) & 1             # $A080 ASL x3 leaves C
                A = w16(w16(idx << 3) + self.dp06 + carry)
            else:                                   # 'dp26' $9FEA
                self.dp0A += 1
                X = self.dp26
                A = mem[X] | (mem[w16(X + 1)] << 8)
            mem[self.Y] = A & 0xFF                  # STA $0000,Y
            mem[w16(self.Y + 1)] = (A >> 8) & 0xFF
            self.staged += 1
            # ---- fold $9F88 ----
            if self.Y >= self.dp2E:                 # CPY $2E / BCC $9F9F
                X = self.dp26
                if A != (mem[w16(X + 4)] | (mem[w16(X + 5)] << 8)):
                    a2 = mem[X] | (mem[w16(X + 1)] << 8)
                    mem[w16(X + 4)] = a2 & 0xFF
                    mem[w16(X + 5)] = (a2 >> 8) & 0xFF
                    A = mem[self.Y] | (mem[w16(self.Y + 1)] << 8)
                mem[X] = A & 0xFF
                mem[w16(X + 1)] = (A >> 8) & 0xFF
            X = self.dp12                           # $9F9F LDX $12
            if A != (mem[w16(X + 6)] | (mem[w16(X + 7)] << 8)):
                a2 = mem[w16(X + 2)] | (mem[w16(X + 3)] << 8)
                mem[w16(X + 6)] = a2 & 0xFF
                mem[w16(X + 7)] = (a2 >> 8) & 0xFF
                A = mem[self.Y] | (mem[w16(self.Y + 1)] << 8)
            mem[w16(X + 2)] = A & 0xFF
            mem[w16(X + 3)] = (A >> 8) & 0xFF
            self.dp12 = A
            self.Y = w16(self.Y + 2)
            if w16(self.Y - self.dp2E) & 0x8000:
                continue                            # BMI $9F5F
            X = w16(self.Y - self.dp2E)
            self.dp26 = mem[X] | (mem[w16(X + 1)] << 8)

