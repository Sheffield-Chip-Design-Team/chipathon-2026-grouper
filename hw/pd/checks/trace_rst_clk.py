"""Trace each state element's clock and async reset/set pins in a netlist back to
their source: a port or the output of a non-buffer cell. Buffers, inverters and
clock gates are walked through; inversions and gates on the way are recorded."""
import os, re, sys, collections
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'lec'))
from build_lec import parse
nl = sys.argv[1]
_, cells = parse(nl)
P = 'u_grouper_soc_top.u_grouper_soc_dig_ss.'
drv = {}
for (_, _, ct, n, p) in cells:
    for pin in ('Z', 'ZN', 'Q'):
        if pin in p and p[pin].strip():
            drv[p[pin].strip()] = (ct, n, p, pin)
BUF = re.compile(r'__(clk)?buf_\d+$|__dly[a-z]_\d+$')
INV = re.compile(r'__(clk)?inv_\d+$')
ICG = re.compile(r'__icgtp_\d+$')
SEQ = re.compile(r'__(dff\w*|sdff\w*|lat\w*)_\d+$')
short = lambda s: s.replace('\\', '').replace(P, '').strip()

def trace(net):
    inv, gates = 0, []
    for _ in range(200):
        if net not in drv:
            return short(net), inv, gates          # port / undriven
        ct, n, p, pin = drv[net]
        if BUF.search(ct):   net = p['I'].strip()
        elif INV.search(ct): inv ^= 1; net = p['I'].strip()
        elif ICG.search(ct): gates.append(short(n)); net = p['CLK'].strip()
        else:
            kind = re.sub(r'gf180mcu_fd_sc_mcu7t5v0__', '', ct)
            return f'{short(n)} [{kind}/{pin}]', inv, gates
    return 'LOOP', inv, gates

clk = collections.Counter(); rst = collections.Counter(); ex = {}
for (_, _, ct, n, p) in cells:
    if not SEQ.search(ct):
        continue
    kind = re.sub(r'gf180mcu_fd_sc_mcu7t5v0__|_\d+$', '', ct)
    cpin = next(x for x in ('CLK', 'CLKN', 'E') if x in p)
    neg = cpin == 'CLKN'
    src, inv, g = trace(p[cpin].strip())
    root_gate = [x for x in g if 'reset_controller' in x]
    k = (kind if cpin == 'E' else '', src, 'neg' if neg ^ inv else 'pos', 'root-gated' if root_gate else 'ungated-root',
         f'{len(g) - len(root_gate)} extra gate(s)')
    clk[k] += 1
    for pin in ('RN', 'SETN'):
        if pin in p:
            s, inv, _ = trace(p[pin].strip())
            rk = (pin, s, 'inverted' if inv else '')
            rst[rk] += 1; ex.setdefault(rk, short(n))
    if 'RN' not in p and 'SETN' not in p:
        rst[('none', '', '')] += 1
print('== clock roots (flops)')
for k, v in sorted(clk.items(), key=lambda kv: -kv[1]): print(f'{v:6d}  {k}')
print('== async reset/set sources (flops)')
for k, v in sorted(rst.items(), key=lambda kv: -kv[1]): print(f'{v:6d}  {k}   e.g. {ex.get(k, "")}')
