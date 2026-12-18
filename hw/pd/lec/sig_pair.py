#!/usr/bin/env python3
"""Pair leftover flops by random-simulation signatures of their D functions.

Inputs: impl.blif and ref.blif (signature-mode cuts: paired flops are cutK_*,
leftovers are xiK_* / xrK_*), and unpaired.txt (tag<TAB>instance).
Shared inputs (primary inputs and cutK_Q) get the same random words on both
sides. Every leftover Q gets one common random word per round, so a leftover's
D signature depends only on shared logic. Leftovers whose signatures match one
to one are written as impl<TAB>ref pairs; the exact check validates them.
"""
import random, re, sys, collections

W = 256


def load(path):
    text = open(path).read().replace('\\\n', ' ')
    ins, outs, gates = [], [], []
    cur = None
    for line in text.split('\n'):
        t = line.split()
        if not t or t[0].startswith('#'):
            continue
        if t[0] == '.inputs': ins += t[1:]; cur = None
        elif t[0] == '.outputs': outs += t[1:]; cur = None
        elif t[0] == '.names': cur = [t[1:], []]; gates.append(cur)
        elif t[0].startswith('.'): cur = None
        elif cur is not None:
            cur[1].append(t if len(cur[0]) > 1 else ([''] + t if len(t) == 1 else t))
    return ins, outs, gates


def simulate(ins, outs, gates, val):
    mask = (1 << W) - 1
    v = dict(val)
    pending = gates
    for _ in range(200):
        nxt = []
        for sigs, cover in pending:
            *src, dst = sigs
            if any(s not in v for s in src):
                nxt.append((sigs, cover)); continue
            if not cover:
                v[dst] = 0; continue
            acc = 0
            onset = cover[0][-1] == '1'
            for row in cover:
                pat = row[0] if src else ''
                term = mask
                for s, c in zip(src, pat):
                    if c == '1': term &= v[s]
                    elif c == '0': term &= ~v[s] & mask
                acc |= term
            v[dst] = acc if onset else (~acc & mask)
        if not nxt:
            break
        pending = nxt
    return v


def main():
    impl, ref, unp = sys.argv[1:4]
    I, R = load(impl), load(ref)
    names = dict(l.rstrip('\n').split('\t') for l in open(unp))
    rng = random.Random(1)
    sig = collections.defaultdict(list)
    for rnd in range(4):
        shared = {}
        common = rng.getrandbits(W)
        val_i, val_r = {}, {}
        for side, (ins, _, _), val in (('i', I, val_i), ('r', R, val_r)):
            for p in ins:
                if re.match(r'x[ir]\d+_Q', p):
                    val[p] = common
                else:
                    if p not in shared:
                        shared[p] = rng.getrandbits(W)
                    val[p] = shared[p]
        vi = simulate(*I, val_i)
        vr = simulate(*R, val_r)
        for side, (ins, outs, _), v in (('i', I, vi), ('r', R, vr)):
            for o in outs:
                m = re.match(r'(x[ir]\d+)_D$', o)
                if m:
                    sig[m.group(1)].append(v.get(o))
    by = collections.defaultdict(lambda: ([], []))
    for tag, s in sig.items():
        by[tuple(s)][0 if tag.startswith('xi') else 1].append(tag)
    out, amb, solo = [], 0, 0
    for s, (a, b) in by.items():
        if len(a) == 1 and len(b) == 1:
            out.append(f'{names[a[0]]}\t{names[b[0]]}')
        elif a and b:
            amb += 1
        else:
            solo += len(a) + len(b)
    open('sig_pairs.txt', 'w').write('\n'.join(out) + '\n')
    print(f'signature pairs: {len(out)}, ambiguous groups: {amb}, no partner: {solo}')
    for s, (a, b) in by.items():
        if not (len(a) == 1 and len(b) == 1):
            print('  ', [names[x].split('.')[-1] for x in a], '|', [names[x] for x in b][:4])


if __name__ == '__main__':
    main()
