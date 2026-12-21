"""per-instance switched-node capacitance: SPEF wire cap + liberty input-pin caps of each net,
assigned to the net's driving instance. Output: name,cap_pF"""
import re, sys, collections
spef, lib, srlib, out = sys.argv[1:5]
pincap = {}
for lf in (lib, srlib):
    t = open(lf).read()
    for cm in re.finditer(r'\n\s*cell\s*\(\s*"?([\w]+)"?\s*\)\s*\{', t):
        cell = cm.group(1); end = t.find('\n  cell', cm.end()); body = t[cm.end(): end if end > 0 else len(t)]
        for pm in re.finditer(r'pin\s*\(\s*"?([\w\[\]]+)"?\s*\)\s*\{(.{0,600}?)\n\s*(?:timing|internal_power|\})', body, re.S):
            c = re.search(r'\bcapacitance\s*:\s*([\d.eE+-]+)', pm.group(2))
            if c: pincap[(cell, pm.group(1))] = float(c.group(1))
    bm = re.findall(r'bus\s*\(\s*"?(\w+)"?\s*\)', t)
nm = {}; cap = collections.Counter(); nets = 0
with open(spef) as f:
    mode = None; cur = None
    for l in f:
        if l.startswith('*NAME_MAP'): mode = 'nm'; continue
        if l.startswith('*D_NET'):
            mode = 'net'; p = l.split(); tot = float(p[2]); drv = None; loads = 0.0; nets += 1; continue
        if mode == 'nm':
            if l.startswith('*') and ' ' in l and l[1].isdigit():
                k, v = l.split(None, 1); nm[k] = v.strip()
            elif l.strip() and not l.startswith('*'): pass
            elif l.startswith('*PORTS') or l.startswith('*POWER') or l.startswith('*GROUND'): mode = None
            continue
        if mode == 'net':
            if l.startswith('*I '):
                p = l.split(); inst, pin = p[1].rsplit(':', 1); cell = p[4] if len(p) > 4 else ''
                iname = nm.get(inst, inst)
                if p[2] == 'O': drv = iname
                else: loads += pincap.get((cell, pin), 0.0)
            elif l.startswith('*END'):
                if drv: cap[drv] += tot + loads
                mode = 'nmdone'
print(f"{nets} nets, {len(cap)} driving instances, {len(pincap)} lib pins, total {sum(cap.values()):.1f} pF")
with open(out, 'w') as o:
    for k, v in cap.items(): o.write(f"{k},{v}\n")
