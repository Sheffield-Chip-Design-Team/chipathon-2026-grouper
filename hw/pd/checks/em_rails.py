"""Shared rule for em_sp_pin1.py and em_rail_bound.py: which PDNSim nodes lie
on which Metal1 rail, and which pins are standard-cell rail pins."""
import bisect, csv, re
NODE = re.compile(r"(ITermNode|Node)_(Metal\d)_(-?\d+)_(-?\d+)$")
# PDNSim also puts Metal1 nodes on cells' own metal (pin extensions, tap and
# endcap cells) up to ~1.1 um off a rail's centre line. Rails of one net are
# 7.84 um apart, so 1.3 um cannot reach the next one.
TOL = 1.3


def g(n, dbu=2000):
    m = NODE.match(n)
    return (m.group(1), m.group(2), int(m.group(3)) / dbu, int(m.group(4)) / dbu) if m else None


class Rails:
    def __init__(self, shapes_csv, net, dbu=2000):
        self.r = sorted(tuple(int(v) / dbu for v in row[3:7]) for row in csv.reader(open(shapes_csv))
                        if row[0] == net and row[1] == "wire" and row[2] == "Metal1")
        self.r.sort(key=lambda b: (b[1], b[0])); self.ylo = [b[1] for b in self.r]

    def of(self, x, y, e=0.01):
        i = bisect.bisect_right(self.ylo, y + TOL); best = None
        for j in range(max(0, i - 40), i):
            b = self.r[j]; d = abs(y - (b[1] + b[3]) / 2)
            if b[0] - e <= x <= b[2] + e and d <= TOL and (best is None or d < best[0]): best = (d, j)
        return best[1] if best else None


def cell_pin_rail(rails, links):
    """links: g() of every node a pin is tied to. Returns the rail index if the
    pin is a standard-cell rail pin (every link a Metal1 grid node on one rail),
    else None (a macro pin, a multi-row pin, or a pin off every rail)."""
    if not links or any(q is None or q[0] != "Node" or q[1] != "Metal1" for q in links): return None
    rs = {rails.of(q[2], q[3]) for q in links}
    return rs.pop() if len(rs) == 1 and None not in rs else None
