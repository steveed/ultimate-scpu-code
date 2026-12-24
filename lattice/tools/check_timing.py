"""Worst register-to-register delays from nextpnr's SDF, grouped by rule.

nextpnr gives every path one clock period. The core is built around exceptions
to that (see quartus/ultimate-scpu128.sdc), so this redoes the sums per group.
Usage: check_timing.py design.sdf design.json design.v rules.py [period-ns]
design.json is the netlist given to nextpnr and design.v what it was made from.
Registers are known by the names name_registers.py gave them, memories by their
instance name. A register whose name was optimised away is called module:name,
after the line of design.v that it came from.
If the design has several global buffers on one clock, the difference in arrival
at them is taken off every slack and must stay below what a register-to-register
path always takes, or data could race the later clock.
rules.py defines GROUPS = [(name, start-regex, end-regex, clocks)]; the first
group that matches a start and end decides, and anything else gets one clock."""
import collections, re, sys
from registers import top_module, name_all

sdf, netlist, verilog, rules = sys.argv[1:5]
period = float(sys.argv[5]) if len(sys.argv) > 5 else 20.0
ns = {}
exec(open(rules).read(), ns)
GROUPS = [(n, re.compile(a), re.compile(b), c) for n, a, b, c in ns["GROUPS"]]


identity = name_all(top_module(netlist)[1], verilog)


def who(pin):
    """Readable name of a pin: its register's name if it belongs to one."""
    inst, port = pin.replace("\\", "").rsplit("/", 1)
    return f"{identity.get(inst, inst)}/{port}"


def tokens(path):
    for m in re.finditer(r'"[^"]*"|[()]|[^\s()"]+', open(path).read()):
        yield m[0]


def tree(it):
    out = []
    for t in it:
        if t == "(":
            out.append(tree(it))
        elif t == ")":
            return out
        else:
            out.append(t.strip('"'))
    return out


def worst(*triples):
    """Largest value among (min:typ:max) groups."""
    return max(float(v) for t in triples for x in t for v in x.split(":") if v)


root = tree(tokens(sdf))[0]
scale = 1.0
wires, arcs, launch, setup = collections.defaultdict(list), collections.defaultdict(list), {}, {}
falling = set()                 # pins launched or captured by a falling edge
for item in root[1:]:
    if item[0] == "TIMESCALE":
        t = "".join(item[1:])
        scale = float(re.match(r"[\d.]+", t)[0]) * (1e-3 if "ps" in t else 1.0)
    if item[0] != "CELL":
        continue
    inst = next((x[1] for x in item if x[0] == "INSTANCE" and len(x) > 1), "")
    checks = [c for part in item if part[0] == "TIMINGCHECK" for c in part[1:]
              if c[0] in ("SETUPHOLD", "SETUP")]
    edge = {}
    for c in checks:
        pin = f"{inst}/{c[1][1]}"
        setup[pin] = max(setup.get(pin, -9), worst(c[3]) * scale)
        edge[c[2][1]] = c[2][0]
        if c[2][0] == "negedge":
            falling.add(pin)
    for part in item:
        if part[0] == "DELAY":
            for d in part[1][1:]:
                if d[0] == "INTERCONNECT":
                    wires[d[1]].append((d[2], worst(*d[3:]) * scale))
                elif d[0] == "IOPATH":
                    out = f"{inst}/{d[2]}"
                    if re.match(r"W?CLK|WCK", d[1]):
                        launch[out] = max(launch.get(out, 0), worst(*d[3:]) * scale)
                        if edge.get(d[1]) == "negedge":
                            falling.add(out)
                    else:
                        arcs[f"{inst}/{d[1]}"].append((out, worst(*d[3:]) * scale))
if not launch or not setup:
    sys.exit("no registers found; SDF layout not understood")
edges = lambda n: arcs.get(n, []) + wires.get(n, [])


def arrivals(starts):
    """Longest path from every start; combinational loops are an error."""
    order, state = [], {}
    for s in starts:
        stack = [(s, iter(edges(s)))] if s not in state else []
        state.setdefault(s, 1)
        while stack:
            n, it = stack[-1]
            for m, _ in it:
                if state.get(m) == 1:
                    sys.exit(f"combinational loop through {m}")
                if m not in state:
                    state[m] = 1
                    stack.append((m, iter(edges(m))))
                    break
            else:
                state[n] = 2
                order.append(n)
                stack.pop()
    at, via = dict(starts), {}
    for n in reversed(order):
        if n in at:
            for m, d in edges(n):
                if at[n] + d > at.get(m, -1):
                    at[m], via[m] = at[n] + d, n
    return at, via


# Global buffers that split_clock.py put on one clock.
LONGEST_SKEW = 0.4              # ns; ECP5 clock-to-Q alone is about 0.5
sources = collections.defaultdict(list)
for start, ends in wires.items():
    for end, d in ends:
        if re.search(r"_buffer/CLKI$", end):
            sources[start].append(d)
        if re.search(r"_buffer/CLKO$", start) and re.search(r"_buffer/CLKI$", end):
            sys.exit(f"{end} is fed by another buffer")
skew = max((max(d) - min(d) for d in sources.values()), default=0.0)

# One pass per set of starts that the rules treat alike.
classes = collections.defaultdict(dict)
for pin, d in launch.items():
    classes[tuple(bool(a.search(who(pin))) for _, a, _, _ in GROUPS), pin in falling][pin] = d
result, late = {}, collections.defaultdict(dict)
for (key, fell), starts in classes.items():
    at, via = arrivals(starts)
    for pin, s in setup.items():
        if pin not in at:
            continue
        for hit, (name, _, b, clocks) in zip(key, GROUPS):
            if hit and b.search(who(pin)):
                break
        else:
            name, clocks = "everything else", 1
        if fell != (pin in falling):
            name, clocks = name + ", opposite edge", clocks - 0.5
        need = at[pin] + s + skew
        if need > clocks * period:
            end = re.sub(r"\[.*|/.*", "", who(pin))
            n = pin
            while n in via:
                n = via[n]
            late[name][end] = max(late[name].get(end, (0,)), (need, who(n)))
        if name not in result or need > result[name][0]:
            path, n = [pin], pin
            while n in via:
                n = via[n]
                path.append(n)
            result[name] = (need, clocks, path[::-1])
unknown = sum(k == v for k, v in identity.items())
if unknown:
    print(f"{unknown} registers could not be named")
print(f"{len(launch)} register outputs, {len(setup)} register inputs")
bad = skew > LONGEST_SKEW
if sources:
    print(f"{'FAIL' if bad else 'ok  '} clock buffers {skew:.2f} ns apart, limit {LONGEST_SKEW}")
for name, (need, clocks, path) in sorted(result.items(), key=lambda x: x[1][1] * period - x[1][0]):
    slack = clocks * period - need
    bad |= slack < 0
    print(f"{'FAIL' if slack < 0 else 'ok  '} {name}: {need:.1f} ns of {clocks * period:.0f}, slack {slack:.1f}")
    print(f"      {who(path[0])}\n   -> {who(path[-1])}  ({len(path) // 2 - 1} levels)")
for name, ends in late.items():
    print(f"\nlate, {name}:")
    for end, (need, start) in sorted(ends.items(), key=lambda x: -x[1][0]):
        print(f"  {need:5.1f} ns  {end}  from {start}")
sys.exit(bad)
