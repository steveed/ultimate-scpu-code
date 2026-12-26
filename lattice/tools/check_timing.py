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
Registers on different clocks must meet the shorter period if the clocks belong
together, since their edges coincide; between families nothing is checked. The
optional CLOCKS = [(net-regex, period-ns, family)] says which is which, and
IGNORE = [(start-regex, end-regex, reason)] leaves out paths that do not matter.
EARLIEST_CROSSING is the least time from one clock to a register on another, but
for MAY_CROSS_EARLY, a list like IGNORE.
CROSSING_MARGIN is taken off the time between two clocks. PINS = [(name,
start-regex, end-regex, ns)] bounds the way to output pins, without the pads.
rules.py defines GROUPS = [(name, start-regex, end-regex, clocks)]; the first
group that matches a start and end decides, and anything else gets one clock."""
import collections, heapq, re, sys
from registers import top_module, name_all

sdf, netlist, verilog, rules = sys.argv[1:5]
period = float(sys.argv[5]) if len(sys.argv) > 5 else 20.0
ns = {}
exec(open(rules).read(), ns)
GROUPS = [(n, re.compile(a), re.compile(b), c) for n, a, b, c in ns["GROUPS"]]


top = top_module(netlist)[1]
identity = name_all(top, verilog)
# Name pads after their ports, as nextpnr does those that it adds itself.
port_of = {bit: name + (f"[{i}]" if len(p["bits"]) > 1 else "")
           for name, p in top["ports"].items() for i, bit in enumerate(p["bits"])}
identity.update({name: port_of[c["connections"]["B"][0]] + "$tr_io"
                 for name, c in top["cells"].items() if c["type"] == "TRELLIS_IO"})
CLOCKS = [(re.compile(n), p, f) for n, p, f in ns.get("CLOCKS", [])]
IGNORE = [(re.compile(a), re.compile(b)) for a, b, _ in ns.get("IGNORE", [])]
net_names = collections.defaultdict(list)
for name, net in top["netnames"].items():
    for bit in net["bits"]:
        net_names[bit].append(name)


def clock_of(inst, port):
    """(period, family) of the clock at a pin."""
    bits = top["cells"].get(inst.replace("\\", ""), {}).get("connections", {}).get(port)
    for regex, p, family in CLOCKS:
        if bits and any(regex.search(n) for n in net_names[bits[0]]):
            return p, family
    return period, "main"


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


def least(*triples):
    return min(float(v) for t in triples for x in t for v in x.split(":") if v)


root = tree(tokens(sdf))[0]
scale = 1.0
wires, arcs, launch, setup = collections.defaultdict(list), collections.defaultdict(list), {}, {}
clocks_at = {}                  # {pin: (period, family)}
quick, hold = {}, {}            # {(from, to) or launching pin: least delay}, {pin: hold}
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
        if len(c) > 4:
            hold[pin] = max(hold.get(pin, -9), worst(c[4]) * scale)
        edge[c[2][1]] = c[2][0]
        clocks_at[pin] = clock_of(inst, c[2][1])
        if c[2][0] == "negedge":
            falling.add(pin)
    for part in item:
        if part[0] == "DELAY":
            for d in part[1][1:]:
                if d[0] == "INTERCONNECT":
                    wires[d[1]].append((d[2], worst(*d[3:]) * scale))
                    quick[d[1], d[2]] = least(*d[3:]) * scale
                elif d[0] == "IOPATH":
                    out = f"{inst}/{d[2]}"
                    if re.match(r"W?CLK|WCK", d[1]):
                        launch[out] = max(launch.get(out, 0), worst(*d[3:]) * scale)
                        quick[out] = min(quick.get(out, 99), least(*d[3:]) * scale)
                        clocks_at[out] = clock_of(inst, d[1])
                        if edge.get(d[1]) == "negedge":
                            falling.add(out)
                    else:
                        arcs[f"{inst}/{d[1]}"].append((out, worst(*d[3:]) * scale))
                        quick[f"{inst}/{d[1]}", out] = least(*d[3:]) * scale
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


# Global buffers fed from one source: nextpnr's own and those of split_clock.py.
BUFFER = r"(_buffer|\$gbuf\$[^/]*)/"
LONGEST_SKEW = 0.4              # ns; ECP5 clock-to-Q alone is about 0.5
sources = collections.defaultdict(list)
for start, ends in wires.items():
    for end, d in ends:
        if re.search(BUFFER + "CLKI$", end):
            sources[start.rsplit("/", 1)[0]].append(d)      # all outputs of a PLL
        if re.search(BUFFER + "CLKO$", start) and re.search(BUFFER + "CLKI$", end):
            sys.exit(f"{end} is fed by another buffer")
skew = max((max(d) - min(d) for d in sources.values()), default=0.0)

# One pass per set of starts that the rules treat alike.
classes = collections.defaultdict(dict)
for pin, d in launch.items():
    skip = tuple(bool(a.search(who(pin))) for a, _ in IGNORE)
    classes[tuple(bool(a.search(who(pin))) for _, a, _, _ in GROUPS), pin in falling,
            clocks_at[pin], skip][pin] = d
result, late, apart = {}, collections.defaultdict(dict), collections.Counter()
for (key, fell, (p_from, family), skip), starts in classes.items():
    at, via = arrivals(starts)
    for pin, s in setup.items():
        if pin not in at:
            continue
        p_to, other = clocks_at[pin]
        if other != family:
            apart[f"{family} to {other}"] += 1
            continue
        if any(hit and b.search(who(pin)) for hit, (_, b) in zip(skip, IGNORE)):
            continue
        for hit, (name, _, b, clocks) in zip(key, GROUPS):
            if hit and b.search(who(pin)):
                break
        else:
            name, clocks = "everything else", 1
        unit = min(p_from, p_to)
        margin = 0.0 if p_from == p_to else ns.get("CROSSING_MARGIN", 0.0)
        if p_from != p_to:
            name += f", {p_from:g} to {p_to:g} ns clock"
        elif p_from != period:
            name += f", {p_from:g} ns clock"
        if fell != (pin in falling):
            name, clocks = name + ", opposite edge", clocks - 0.5
        need = at[pin] + s + skew + margin
        limit = clocks * unit
        if need > limit:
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
            result[name] = (need, limit, path[::-1])
# Between two clocks of one family, data must also not arrive too early: before
# the later clock has taken what was there. nextpnr does not check this at all.
unnamed = re.compile(r"\$(DPRAM_COMB|IOL)")         # nextpnr's own cells, of unknown clock
early, least_time = [], ns.get("EARLIEST_CROSSING", 0.0)
allowed = [(re.compile(a), re.compile(b)) for a, b, _ in ns.get("MAY_CROSS_EARLY", [])]
by_clock = collections.defaultdict(dict)
for pin in launch:
    by_clock[clocks_at[pin], pin in falling][pin] = quick[pin]
for ((p_from, family), fell), starts in by_clock.items() if least_time else ():
    at, via = dict(starts), {}
    heap = [(d, p) for p, d in starts.items()]
    heapq.heapify(heap)
    while heap:
        d, n = heapq.heappop(heap)
        for m, _ in edges(n) if d == at[n] else ():
            if d + quick[n, m] < at.get(m, 1e9):
                at[m], via[m] = d + quick[n, m], n
                heapq.heappush(heap, (at[m], m))
    for pin in setup:
        if pin not in at or clocks_at[pin][1] != family or clocks_at[pin][0] == p_from \
                or unnamed.search(pin) or (pin in falling) != fell:
            continue
        n = pin
        while n in via:
            n = via[n]
        if n in starts and not unnamed.search(n) and not any(a.search(who(n)) and b.search(who(pin)) for a, b in allowed):
            early.append((at[pin] - hold.get(pin, 0.0), who(n), who(pin)))
early.sort()

# Pads have no cell of their own in the graph: a path starts at O, ends at I or T.
pads = {n for n in wires if re.search(r"\$tr_io/O$", who(n))}
outs = {e for ends in wires.values() for e, _ in ends if re.search(r"\$tr_io/[IT]$", who(e))}
pins = []
for name, a, b, limit in ns.get("PINS", []):
    if not any(re.search(b, f"{p}$tr_io/T") for p in port_of.values()):
        continue                        # a design without these pins
    starts = {p: d for p, d in {**dict.fromkeys(pads, 0.0), **launch}.items() if re.search(a, who(p))}
    if a == ".":
        starts = launch
    at, via = arrivals(starts)
    ends = [e for e in outs if e in at and re.search(b, who(e))]
    if not ends:
        sys.exit(f"no path for the pin rule: {name}")
    end = max(ends, key=at.get)
    n = end
    while n in via:
        n = via[n]
    pins.append((limit - at[end], name, at[end], limit, who(n), who(end), len(ends)))
unknown = sum(k == v for k, v in identity.items())
if unknown:
    print(f"{unknown} registers could not be named")
print(f"{len(launch)} register outputs, {len(setup)} register inputs")
bad = skew > LONGEST_SKEW
if sources:
    print(f"{'FAIL' if bad else 'ok  '} clock buffers {skew:.2f} ns apart, limit {LONGEST_SKEW}")
for name, (need, limit, path) in sorted(result.items(), key=lambda x: x[1][1] - x[1][0]):
    slack = limit - need
    bad |= slack < 0
    print(f"{'FAIL' if slack < 0 else 'ok  '} {name}: {need:.1f} ns of {limit:g}, slack {slack:.1f}")
    print(f"      {who(path[0])}\n   -> {who(path[-1])}  ({len(path) // 2 - 1} levels)")
if early:
    bad |= early[0][0] < least_time
    print(f"{'FAIL' if early[0][0] < least_time else 'ok  '} earliest between two clocks: {early[0][0]:.2f} ns, at least {least_time:g}")
    for d, a, b in [e for e in early if e[0] < least_time][:8] or early[:1]:
        print(f"      {a}\n   -> {b}  {d:.2f}")
for slack, name, need, limit, start, end, count in pins:
    bad |= slack < 0
    print(f"{'FAIL' if slack < 0 else 'ok  '} pins, {name}: {need:.1f} ns of {limit:g}, slack {slack:.1f}")
    print(f"      {start}\n   -> {end}  (worst of {count})")
if apart:
    print("not checked, unrelated clocks:", ", ".join(f"{k} ({n})" for k, n in apart.items()))
for name, ends in late.items():
    print(f"\nlate, {name}:")
    for end, (need, start) in sorted(ends.items(), key=lambda x: -x[1][0]):
        print(f"  {need:5.1f} ns  {end}  from {start}")
sys.exit(bad)
