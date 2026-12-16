#!/usr/bin/env python3
"""Cut two gate-level netlists at their state elements so they can be compared
combinationally (a standard LEC setup).

gold: a fresh synthesis of the RTL; gate: final/nl (synthesis + PnR + ECOs).
State elements (flops, ICGs, SRAM macros) are paired by instance name. Where the
names differ only by Yosys' _NNN_ numbering, they are paired in order within the
same module and must have the same cell type. Each cut cell's outputs become
pseudo-inputs and its inputs become pseudo-outputs, both named after the gate
instance, so the two cut netlists share every port name.
"""
import re, sys, collections

CELL_RE = re.compile(r'^\s*(gf180mcu_\S+|\w+)\s+(\\\S+|\w+)\s*\((.*)$')
SEQ = re.compile(r'gf180mcu_fd_sc_mcu7t5v0__(dff\w*|icgtp|lat\w*|sdff\w*)_\d+$|gf180mcu_ocd_ip_sram')
OUT_PINS = {'Q', 'QN'}


def parse(path):
    lines = open(path).read().split('\n')
    cells = []          # (start, end, celltype, name, {pin: expr})
    i = 0
    while i < len(lines):
        m = CELL_RE.match(lines[i])
        if m and not lines[i].lstrip().startswith(('module', 'input', 'output', 'wire', 'assign')):
            j = i
            while not lines[j].rstrip().endswith(');'):
                j += 1
            body = m.group(3) + ' ' + ' '.join(lines[i + 1:j + 1])
            pins = pin_scan(body)
            cells.append((i, j, m.group(1), m.group(2), pins))
            i = j + 1
        else:
            i += 1
    return lines, cells


def pin_scan(body):
    """.PIN(expr) pairs; expr may hold escaped identifiers (\\name ending in
    whitespace), bit selects and {concatenations}."""
    pins, k = {}, 0
    while True:
        k = body.find('.', k)
        if k < 0:
            return pins
        m = re.match(r'\.(\w+)\(', body[k:])
        if not m:
            k += 1
            continue
        pin, k = m.group(1), k + m.end()
        depth, expr = 1, ''
        while depth:
            ch = body[k]
            if ch == '\\':                      # escaped identifier: up to whitespace
                e = k
                while not body[e].isspace():
                    e += 1
                expr += body[k:e] + ' '
                k = e
                continue
            depth += ch == '('
            depth -= ch == ')'
            if depth:
                expr += ch
            k += 1
        pins[pin] = expr.strip()


def base(ct):
    return re.sub(r'_\d+$', '', ct)


def module_of(name):
    return re.sub(r'\._\d+_$', '', name.lstrip('\\'))


def cut(lines, cells, rename, ids, top):
    """Replace every sequential cell with port assignments; returns new text."""
    drop = set()
    new_ports, assigns = [], []
    for (s, e, ct, name, pins) in cells:
        if not SEQ.search(ct):
            continue
        key = rename.get(name, name)
        tag = ids[key]
        drop.update(range(s, e + 1))
        for pin, expr in sorted(pins.items()):
            expr = expr.strip()
            if not expr:
                continue
            port = f'{tag}_{pin}'
            # width of the connection: count bits of a concatenation/bus
            if pin in OUT_PINS:
                new_ports.append(('input', port, expr))
                assigns.append(f'  assign {expr} = {port} ;')
            else:
                new_ports.append(('output', port, expr))
                assigns.append(f'  assign {port} = {expr} ;')
    out = [l for k, l in enumerate(lines) if k not in drop]
    text = '\n'.join(out)
    # add ports to the top module header and declarations
    decl = []
    for d, p, expr in new_ports:
        w = width(expr)
        decl.append(f'  {d} {"[%d:0] " % (w - 1) if w > 1 else ""}{p};')
    hdr = re.search(r'module\s+' + re.escape(top) + r'\s*\((.*?)\);', text, re.S)
    plist = hdr.group(1).rstrip() + ',\n    ' + ',\n    '.join(p for _, p, _ in new_ports)
    text = text[:hdr.start(1)] + plist + text[hdr.end(1):]
    endm = text.rfind('endmodule')
    text = text[:endm] + '\n'.join(decl + assigns) + '\n' + text[endm:]
    return text


BUS = {}


def width(expr):
    expr = expr.strip()
    if expr.startswith('{'):
        return sum(width(x) for x in split_concat(expr[1:-1]))
    m = re.match(r"(\d+)'[bhd]", expr)
    if m:
        return int(m.group(1))
    m = re.search(r'\[(\d+):(\d+)\]$', expr)
    if m:
        return abs(int(m.group(1)) - int(m.group(2))) + 1
    if re.search(r'\[\d+\]$', expr):
        return 1
    return BUS.get(expr.split()[0], 1)


def split_concat(s):
    parts, depth, cur = [], 0, ''
    for ch in s:
        if ch == ',' and depth == 0:
            parts.append(cur); cur = ''
            continue
        depth += ch == '{'
        depth -= ch == '}'
        cur += ch
    parts.append(cur)
    return [p.strip() for p in parts if p.strip()]


def buses(lines):
    for l in lines:
        m = re.match(r'\s*(?:wire|input|output)\s+\[(\d+):(\d+)\]\s+(\S+?)\s*;', l)
        if m:
            BUS[m.group(3)] = abs(int(m.group(1)) - int(m.group(2))) + 1


def main():
    gold_p, gate_p, outdir, top = sys.argv[1:5]
    gl, gc = parse(gold_p)
    tl, tc = parse(gate_p)
    buses(gl); buses(tl)
    gseq = {n: ct for (_, _, ct, n, _) in gc if SEQ.search(ct)}
    tseq = {n: ct for (_, _, ct, n, _) in tc if SEQ.search(ct)}
    assert len(gseq) == len(tseq), (len(gseq), len(tseq))
    qnet = lambda pins: (pins.get('Q') or '').strip()
    gq = {qnet(p): n for (_, _, ct, n, p) in gc if SEQ.search(ct) and qnet(p)}
    tq = {qnet(p): n for (_, _, ct, n, p) in tc if SEQ.search(ct) and qnet(p)}
    # PnR buffers flop outputs that drive ports; the name moves to the buffer's Z.
    fwd = collections.defaultdict(list)
    for (_, _, ct, n, p) in tc:
        if re.search(r'__(clk)?buf_\d+$', ct) and 'I' in p and 'Z' in p:
            fwd[p['I'].strip()].append(p['Z'].strip())
    for q, n in list(tq.items()):
        if re.match(r'net\d+$', q):
            todo = list(fwd.get(q, []))
            while todo:
                z = todo.pop()
                if z in gq and z not in tq:
                    tq[z] = n
                todo += fwd.get(z, [])
    rename = {}
    for q, x in gq.items():                       # 1) same Q net name
        if q in tq and base(gseq[x]) == base(tseq[tq[q]]):
            rename[x] = tq[q]
    used = set(rename.values())
    for x in gseq:                                 # 2) macros etc.: same instance name
        if x not in rename and x in tseq and x not in used and base(gseq[x]) == base(tseq[x]):
            rename[x] = x; used.add(x)
    og = collections.defaultdict(list); ot = collections.defaultdict(list)
    num = lambda n: int((re.search(r'_(\d+)_$', n) or re.search(r'(\d+)', n)).group(1))
    for n in gseq:
        if n not in rename: og[(module_of(n), base(gseq[n]))].append(n)
    for n in tseq:
        if n not in used: ot[(module_of(n), base(tseq[n]))].append(n)
    by_order = set()
    for k in set(og) | set(ot):                    # 3) by order within module + type
        a, b = sorted(og[k], key=num), sorted(ot[k], key=num)
        if len(a) != len(b): print("UNEVEN", k, len(a), len(b), a[:2], b[:2]); continue
        for x, y in zip(a, b):
            rename[x] = y; by_order.add(x)
    # Clock gates: CTS renames their Q nets, so pair each by the flops it clocks
    # (following buffers in the gate netlist).
    def icg_sig(cells, flop_id):
        drv = {}
        for (_, _, ct, n, p) in cells:
            if re.search(r'__(clk)?buf_\d+$', ct) and 'Z' in p:
                drv[p['Z'].strip()] = p['I'].strip()
        icg_q = {p['Q'].strip(): n for (_, _, ct, n, p) in cells if 'icgtp' in ct}
        sig = collections.defaultdict(set)
        for (_, _, ct, n, p) in cells:
            if SEQ.search(ct) and 'icgtp' not in ct and 'CLK' in p:
                net = p['CLK'].strip()
                while net in drv:
                    net = drv[net]
                if net in icg_q:
                    sig[icg_q[net]].add(flop_id(n))
        return {n: frozenset(v) for n, v in sig.items()}
    g_icg = [n for n in gseq if 'icgtp' in gseq[n]]
    for n in g_icg:
        rename.pop(n, None)
    gsig = icg_sig(gc, lambda n: rename[n])
    tsig = icg_sig(tc, lambda n: n)
    bysig = {v: k for k, v in tsig.items()}
    assert len(bysig) == len(tsig), 'two gate ICGs clock the same flops'
    unpaired = [n for n in g_icg if gsig.get(n) not in bysig]
    for n in g_icg:
        if n not in unpaired:
            rename[n] = bysig[gsig[n]]
    print(f'clock gates: {len(g_icg) - len(unpaired)}/{len(g_icg)} paired by the flops they clock')
    for n in unpaired:
        print('  UNPAIRED ICG', n, len(gsig.get(n, ())), 'flops')
    assert len(set(rename.values())) == len(tseq)
    ids = {n: f'cut{k}' for k, n in enumerate(sorted(tseq))}
    open(f'{outdir}/gold_cut.v', 'w').write(cut(gl, gc, rename, ids, top))
    open(f'{outdir}/gate_cut.v', 'w').write(cut(tl, tc, {}, ids, top))
    open(f'{outdir}/state_map.txt', 'w').write(
        '\n'.join(f'{ids[y]} {y} <= {x} ({gseq[x]} / {tseq[y]})' for x, y in sorted(rename.items(), key=lambda kv: ids[kv[1]])))
    # Clock gates were re-paired above, whatever step 1-3 gave them.
    n_icg = len(g_icg) - len(unpaired)
    n_order = len([x for x in by_order if 'icgtp' not in gseq[x]])
    print(f'state elements: {len(tseq)} ({len(tseq) - n_icg - n_order} by Q net or name, '
          f'{n_order} by order within module and cell type, {n_icg} clock gates by the flops they clock; '
          f'all cell types match)')


if __name__ == '__main__':
    main()
