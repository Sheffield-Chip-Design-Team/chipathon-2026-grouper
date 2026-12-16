import os, re, sys, collections
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'lec'))
src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'trace_rst_clk.py')).read().split("clk = collections.Counter()")[0]
exec(src.replace("nl = sys.argv[1]", "nl = sys.argv[1]"))
dom = {}
for (_, _, ct, n, p) in cells:
    if SEQ.search(ct):
        cp = next(x for x in ('CLK', 'CLKN', 'E') if x in p)
        dom[n] = trace(p[cp].strip())[0]
OUTP = ('Z', 'ZN', 'Q')
def fanin_flops(net, seen):
    out = set(); todo = [net]
    while todo:
        x = todo.pop()
        if x in seen: continue
        seen.add(x)
        if x not in drv:
            out.add(('port', short(x))); continue
        ct, n, p, pin = drv[x]
        if SEQ.search(ct) or 'ocd_ip_sram' in ct:
            out.add((n, None)); continue
        if ICG.search(ct):
            continue
        todo += [v.strip() for k, v in p.items() if k not in OUTP and v.strip() and not v.strip().startswith(("1'b", "1'h"))]
    return out
cross = collections.defaultdict(list)
for (_, _, ct, n, p) in cells:
    if not SEQ.search(ct) or 'D' not in p:
        continue
    for (f, _) in fanin_flops(p['D'].strip(), set()):
        if f == 'port': continue
        if f in dom and dom[f] != dom[n]:
            cross[(dom[f], dom[n])].append((short(f), short(n)))
for k, v in cross.items():
    print(f'== {k[0]} -> {k[1]}: {len(v)} flop-to-flop arcs, {len(set(d for _, d in v))} destination flops')
    by = collections.Counter(re.sub(r'\._\d+_$', '', d) for _, d in v)
    for m, c in by.most_common(): print(f'   {c:4d} into {m}')

# qualification: each bridge data-capture flop must load only under a handshake
# signal that has come through that side's synchroniser
B = 'u_cpu_ss.u_dtm.dtm_core.inst_hazard3_apb_async_bridge'
byname = {short(n): (ct, n, p) for (_, _, ct, n, p) in cells}
def gate_enable_cone(p):
    net = (p.get('CLK') or p.get('CLKN')).strip()
    cone = set()
    while net in drv:
        ct, n, pp, pin = drv[net]
        if ICG.search(ct):
            cone |= {f for f, _ in fanin_flops(pp['E'].strip(), set())}
            net = pp['CLK'].strip()
        elif BUF.search(ct) or INV.search(ct): net = pp['I'].strip()
        else: break
    return cone
def downstream_of_sync(f, sync, b):
    # f is the sync's last stage, or a same-domain flop fed (transitively, <=3 levels) by it
    frontier = {f}
    for _ in range(4):
        if frontier & sync: return True
        nxt = set()
        for x in frontier:
            ct, n, p = byname.get(short(x), (None, None, {}))
            if 'D' in p: nxt |= {g for g, _ in fanin_flops(p['D'].strip(), set()) if g != 'port' and dom.get(g) == b}
        frontier = nxt
    return False
for (a, b), v in cross.items():
    right = '.sync_req' if b == 'clk' else '.sync_ack'
    if os.environ.get('CDC_NEGATIVE'):   # self-test: the wrong synchroniser must fail every flop
        right = '.sync_ack' if b == 'clk' else '.sync_req'
    sync = {n for (_, _, ct, n, p) in cells if short(n).startswith(B + right)}
    bad = []; how = collections.Counter()
    for d in sorted(set(d for _, d in v)):
        if '.sync_' in d: continue
        ct, n, p = byname[d]
        qd = {f for f, _ in fanin_flops(p['D'].strip(), set()) if f != 'port' and dom.get(f) == b}
        qe = {f for f in gate_enable_cone(p) if dom.get(f) == b}
        via = 'gate-enable' if any(downstream_of_sync(f, sync, b) for f in qe) else ('D-logic' if any(downstream_of_sync(f, sync, b) for f in qd) else None)
        how[via] += 1
        if via is None:
            bad.append(d)
    print(f'{a}->{b}: {len(set(d for _, d in v)) - 1} data-capture flops, {len(bad)} not qualified by the synchronised handshake', dict(how), bad[:3])
