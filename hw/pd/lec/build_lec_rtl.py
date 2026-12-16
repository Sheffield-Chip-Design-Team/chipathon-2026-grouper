#!/usr/bin/env python3
"""Synthesis vs RTL: cut LibreLane's synthesised netlist (impl) and an
independent Yosys reference netlist of the same RTL (ref) at their flops.

ref: read_slang + `synth -flatten -noabc` + dffunmap + dfflibmap (no clock
     gating; enables are already logic in front of D).
impl: LibreLane synthesis, with clock gates it inserted (icgtp instances that
     do not exist in ref) folded back: a flop clocked through such a gate gets
     D' = (E | TE) ? D : Q and the gate's CLK as its clock.
Flops are paired by Q net name, then by order within (module, cell type).
Unpaired flops are reported; they become free inputs (Q) and unchecked
outputs (D), so the check stays sound but is incomplete for them.
"""
import re, sys, collections
from build_lec import parse, base, module_of, width, buses, SEQ, OUT_PINS


def bufmaps(cells):
    back, fwd = {}, collections.defaultdict(list)
    for (_, _, ct, n, p) in cells:
        if re.search(r'__(clk)?buf_\d+$', ct) and 'I' in p and 'Z' in p:
            back[p['Z'].strip()] = p['I'].strip()
            fwd[p['I'].strip()].append(p['Z'].strip())
    return back, fwd


def main():
    ref_p, impl_p, outdir, top = sys.argv[1:5]
    rl, rc = parse(ref_p)
    il, ic = parse(impl_p)
    buses(rl); buses(il)
    rnames = {n for (_, _, ct, n, _) in rc}
    # clock gates to fold: in impl, not in ref
    fold = {n: p for (_, _, ct, n, p) in ic if 'icgtp' in ct and n not in rnames}
    fold_q = {p['Q'].strip(): n for n, p in fold.items()}
    back, fwd = bufmaps(ic)

    def seqs(cells, skip=()):
        return {n: (base(ct), p) for (_, _, ct, n, p) in cells if SEQ.search(ct) and n not in skip}
    rseq, iseq = seqs(rc), seqs(ic, fold)
    def qn(p):
        q = re.sub(r'\s+', '', (p.get('Q') or ''))
        return q if q.startswith('\\') or not q else '\\' + q
    # alias groups in ref, from simple `assign a = b ;` (bus-to-bus expanded per bit)
    from build_lec import BUS
    ID = r'(\\\S+|[A-Za-z_][\w$]*)'
    def bits(side):
        m = re.fullmatch(ID + r'\s*(?:\[(\d+)(?::(\d+))?\])?', side.strip())
        if not m: return None
        nm = m.group(1) if m.group(1).startswith('\\') else '\\' + m.group(1)
        if m.group(2) is None:
            w = BUS.get(m.group(1), 1)
            return [nm] if w == 1 else [f'{nm}[{i}]' for i in range(w - 1, -1, -1)]
        hi = int(m.group(2)); lo = int(m.group(3)) if m.group(3) else hi
        step = -1 if hi >= lo else 1
        return [f'{nm}[{i}]' for i in range(hi, lo + step, step)]
    parent = {}
    def find(x):
        while parent.get(x, x) != x:
            parent[x] = parent.get(parent[x], parent[x]); x = parent[x]
        return x
    for l in rl:
        m = re.match(r'\s*assign\s+(.+?)\s*=\s*(.+?)\s*;\s*$', l)
        if not m: continue
        a, b = bits(m.group(1)), bits(m.group(2))
        if a and b and len(a) == len(b):
            for x, y in zip(a, b):
                parent[find(x)] = find(y)
    groups = collections.defaultdict(set)
    for x in list(parent):
        groups[find(x)].add(x)
    rq = {}
    for n, (_, p) in rseq.items():
        q = qn(p)
        if not q: continue
        for alias in groups.get(find(q), set()) | {q}:
            rq.setdefault(alias, n)
    iq = {qn(p): n for n, (_, p) in iseq.items() if qn(p)}
    pair = {}                          # impl name -> ref name
    for q, n in iq.items():
        if q in rq and rseq[rq[q]][0] == iseq[n][0]:
            pair[n] = rq[q]
    used = set(pair.values())
    for n in iseq:                     # same instance name (macros, RTL-instantiated cells)
        if n not in pair and n in rseq and n not in used and rseq[n][0] == iseq[n][0]:
            pair[n] = n; used.add(n)
    # 2b) whole registers under different alias names: same flop module, cell
    #     type and bit-index set, and exactly one candidate on each side
    def regkey(n, seq, q):
        m = re.fullmatch(r'(.*?)(?:\[(\d+)\])?', q)
        return ("", seq[n][0], m.group(1)), int(m.group(2)) if m.group(2) else -1
    ri, rr = collections.defaultdict(dict), collections.defaultdict(dict)
    for n in iseq:
        if n not in pair and qn(iseq[n][1]):
            k, b = regkey(n, iseq, qn(iseq[n][1])); ri[k][b] = n
    for n in rseq:
        if n not in used and qn(rseq[n][1]):
            k, b = regkey(n, rseq, qn(rseq[n][1])); rr[k][b] = n
    cand = collections.defaultdict(list)
    for kr, bits_r in rr.items():
        cand[(kr[0], kr[1], frozenset(bits_r))].append(kr)
    by_reg = 0
    for ki, bits_i in ri.items():
        c = cand.get((ki[0], ki[1], frozenset(bits_i)), [])
        others = [k for k, v in ri.items() if (k[0], k[1], frozenset(v)) == (ki[0], ki[1], frozenset(bits_i))]
        if len(c) == 1 and len(others) == 1 and len(bits_i) > 1:
            for b, n in bits_i.items():
                pair[n] = rr[c[0]][b]; used.add(rr[c[0]][b]); by_reg += 1
            print(f'  by register: {ki[2]} <= {c[0][2]} ({len(bits_i)} bits)')
    import os
    extra = os.environ.get('EXTRA_PAIRS')
    if extra:                          # impl<TAB>ref lines, e.g. from sig_pair.py
        k = 0
        for l in open(extra):
            if not l.strip() or l.startswith('#'):
                continue
            i, r = l.rstrip('\n').split('\t')
            if i.startswith('Q:'): i = iq.get(i[2:], i)     # pair by Q net name
            if r.startswith('Q:'): r = rq.get(r[2:], r)
            if i in iseq and r in rseq and i not in pair and iseq[i][0] == rseq[r][0]:
                pair[i] = r; used.add(r); k += 1
        print(f'  extra pairs applied: {k}')
    num = lambda n: int((re.search(r'_(\d+)_$', n) or re.search(r'(\d+)', n) or re.search('()', '0')).group(1) or 0)
    gi, gr = collections.defaultdict(list), collections.defaultdict(list)
    for n in iseq:
        if n not in pair: gi[(module_of(n), iseq[n][0])].append(n)
    for n in rseq:
        if n not in used: gr[(module_of(n), rseq[n][0])].append(n)
    by_order, unp_i, unp_r = 0, [], []
    for k in set(gi) | set(gr):
        a, b = sorted(gi[k], key=num), sorted(gr[k], key=num)
        if len(a) != len(b):
            unp_i += a; unp_r += b
            continue
        for x, y in zip(a, b):
            pair[x] = y; by_order += 1
    print(f'impl flops+macros {len(iseq)} (after folding {len(fold)} clock gates), ref {len(rseq)}')
    print(f'paired {len(pair)} ({len(pair) - by_order} by Q net/name, {by_order} by order)')
    for n in unp_i: print('  UNPAIRED impl', n, iseq[n][0].split('__')[-1], qn(iseq[n][1]))
    for n in unp_r: print('  UNPAIRED ref ', n, rseq[n][0].split('__')[-1], qn(rseq[n][1]))

    ids = {}
    for k, (i, r) in enumerate(sorted(pair.items())):
        ids[('i', i)] = ids[('r', r)] = f'cut{k}'
    for k, n in enumerate(unp_i): ids[('i', n)] = f'xi{k}'
    for k, n in enumerate(unp_r): ids[('r', n)] = f'xr{k}'
    open(f'{outdir}/unpaired.txt', 'w').write(''.join(
        f'{ids[(sd, n)]}\t{n}\n' for sd, lst in (('i', unp_i), ('r', unp_r)) for n in lst))

    def gate_of(net):
        while net in back:
            if net in fold_q: return fold_q[net]
            net = back[net]
        return fold_q.get(net)

    import os
    const0 = set(filter(None, os.environ.get('CONST0', '').split(',')))
    def emit(lines, cells, side, folding):
        drop, ports, assigns = set(), [], []
        for (s, e, ct, n, p) in cells:
            if folding and n in fold:
                drop.update(range(s, e + 1)); continue
            if not SEQ.search(ct):
                continue
            tag = ids[(side, n)]
            unp = tag.startswith('x')
            drop.update(range(s, e + 1))
            if n in const0:            # proven constant-0 flop (reset 0, D=0 when Q=0)
                assigns.append(f"  assign {p['Q'].strip()} = 1'b0 ;")
                continue
            g = gate_of(p['CLK'].strip()) if folding and 'CLK' in p else None
            for pin, expr in sorted(p.items()):
                expr = expr.strip()
                if not expr: continue
                port = f'{tag}_{pin}'
                if pin in OUT_PINS:
                    ports.append(('input', port, expr)); assigns.append(f'  assign {expr} = {port} ;')
                    continue
                if unp and not os.environ.get('SIG_MODE'):   # unpaired: leave its inputs unchecked
                    continue
                if g and pin == 'D':
                    gp = fold[g]
                    en = f"({gp['E'].strip()} )" + (f" | ({gp['TE'].strip()} )" if gp.get('TE', '').strip() else '')
                    expr = f"(({en}) ? ({expr} ) : {tag}_Q )"
                elif g and pin == 'CLK':
                    expr = fold[g]['CLK'].strip()
                ports.append(('output', port, expr)); assigns.append(f'  assign {port} = {expr} ;')
        if not os.environ.get('SIG_MODE'):   # mirror the other side's unpaired Q inputs
            for (sd, n), t in ids.items():
                if sd != side and t.startswith('x') and n not in const0:
                    ports.append(('input', f'{t}_Q', '1\'b0'))
        out = '\n'.join(l for k, l in enumerate(lines) if k not in drop)
        decl = [f'  {d} {"[%d:0] " % (width(x) - 1) if width(x) > 1 else ""}{q};' for d, q, x in ports]
        hdr = re.search(r'module\s+' + re.escape(top) + r'\s*\((.*?)\);', out, re.S)
        out = out[:hdr.start(1)] + hdr.group(1).rstrip() + ',\n    ' + ',\n    '.join(q for _, q, _ in ports) + out[hdr.end(1):]
        endm = out.rfind('endmodule')
        return out[:endm] + '\n'.join(decl + assigns) + '\n' + out[endm:]

    open(f'{outdir}/ref_cut.v', 'w').write(emit(rl, rc, 'r', False))
    open(f'{outdir}/impl_cut.v', 'w').write(emit(il, ic, 'i', True))
    open(f'{outdir}/rtl_state_map.txt', 'w').write(
        '\n'.join(f'{ids[("i", i)]} {i} <= {r}' for i, r in sorted(pair.items())))


if __name__ == '__main__':
    main()
