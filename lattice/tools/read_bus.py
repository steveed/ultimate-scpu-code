"""Record the expansion port with the bus-listening image (listen/).

Connects the slot buffers only while recording. Usage: read_bus.py [raw-file]"""
import sys, time
from read_probe import Blaster, IDCODE, ER1

MARK, STATUS = 0b101110001011010, 0x1000
NAMES = ([f"A{i}" for i in range(16)] + [f"D{i}" for i in range(8)] +
         "PHI2 DOTCLK R/W BA ROML ROMH IO1 IO2 IRQ NMI EXROM GAME".split())
PHI, RW, BA, ROML, ROMH, IO1, IO2 = 24, 26, 27, 28, 29, 30, 31
CONNECT, EDGES, TOGGLE = 1, 2, 4


class Bus:
    def __init__(self, j):
        self.j, self.ctrl = j, 0

    def scan(self, address):
        word = 0xC0DE << 48 | address << 32 | self.ctrl << 1
        self.j.shift(ER1, 8, ir=True)
        raw = self.j.shift(word >> 1, 64)       # JTAGG delivers TDI a clock late
        self.j.clock([(0, 0)] * 8)
        return raw

    def read(self, addresses):
        """Each scan returns the word the previous one asked for."""
        addresses, out = list(addresses), []
        self.scan(addresses[0])
        for want, following in zip(addresses, addresses[1:] + addresses[-1:]):
            raw = self.scan(following)
            if raw >> 49 != MARK or raw >> 36 & 0x1FFF != want:
                sys.exit(f"bad answer {raw:016x} for word {want:#x}; is the listening image loaded?")
            out.append(raw & (1 << 36) - 1)
        return out

    def status(self):
        return self.read(range(STATUS, STATUS + 7))

    def record(self, edges):
        self.ctrl = CONNECT | (EDGES if edges else 0) | (self.ctrl & TOGGLE ^ TOGGLE)
        self.scan(STATUS)
        for _ in range(50):
            time.sleep(0.02)
            if self.read([STATUS])[0] & 0x18 == 0x10:
                return self.read(range(4096))
        sys.exit("recording never finished: no PHI2 edges?")


def show_lines(low, high):
    for title, pick in (("moving", low & high), ("stuck low", low & ~high), ("stuck high", high & ~low)):
        print(f"  {title}: " + (" ".join(n for i, n in enumerate(NAMES) if pick >> i & 1) or "none"))


def show_timing(samples):
    """How long after each PHI2 pin edge the other lines last moved (10 ns steps)."""
    level = [s >> PHI & 1 for s in samples]
    edges = [i for i in range(1, len(samples)) if level[i] != level[i - 1]]
    for new in (1, 0):
        spans = [(a, b) for a, b in zip(edges, edges[1:]) if level[a] == new]
        if not spans:
            continue
        print(f"  pin {'high' if new else 'low'} for {min(b - a for a, b in spans) * 10}-"
              f"{max(b - a for a, b in spans) * 10} ns; moves after its start:")
        for name, mask in (("address", 0xFFFF), ("data", 0xFF0000), ("R/W", 1 << RW)):
            moved = [(i - a) * 10 for a, b in spans for i in range(a, b)
                     if (samples[i] ^ samples[i - 1]) & mask]
            print(f"    {name:8}" + (f"{min(moved)}-{max(moved)} ns ({len(moved)})" if moved else "none"))


def show_cycles(records):
    for level in (0, 1):
        r = [x for x in records if x >> PHI & 1 == level]
        low = {n: sum(not x >> b & 1 for x in r) for n, b in
               (("R/W", RW), ("BA", BA), ("ROML", ROML), ("ROMH", ROMH), ("IO1", IO1), ("IO2", IO2))}
        print(f"  end of pin-{'high' if level else 'low'} half: {len(r)} records, "
              f"{len({x & 0xFFFF for x in r})} addresses; low count " +
              " ".join(f"{k}={v}" for k, v in low.items()))
    print("  pin  addr data R/W BA")
    for x in records[:48]:
        print(f"   {x >> PHI & 1}   {x & 0xFFFF:04X}  {x >> 16 & 0xFF:02X}   {x >> RW & 1}   {x >> BA & 1}")


def main():
    j = Blaster()
    bus = Bus(j)
    try:
        j.reset()
        if j.shift(0, 32) != IDCODE:
            sys.exit("no LFE5U-25F on the JTAG cable")
        s = bus.status()
        print(f"disconnected: PHI2 {s[3]} Hz, DOTCLK {s[4]} Hz, status {s[0]:09x}, other pins {s[6]:09x}")
        fast = bus.record(edges=False)
        s = bus.status()
        print("connected, 41 us at 10 ns:")
        show_lines(s[1], s[2])
        show_timing(fast)
        slow = bus.record(edges=True)
        s = bus.status()
        print("connected, one record per PHI2 edge:")
        show_lines(s[1], s[2])
        show_cycles(slow)
        if len(sys.argv) > 1:
            with open(sys.argv[1], "w") as f:
                f.writelines(f"{x:09x}\n" for x in fast + slow)
    finally:
        bus.ctrl &= ~CONNECT
        bus.scan(STATUS)
        off = bus.scan(STATUS)
        print("port disconnected again" if off >> 49 == MARK and not off & 1
              else "WARNING: could not confirm that the port is disconnected")
        j.close()


if __name__ == "__main__":
    main()
