import random, sys, collections, re
from sig_pair import load, simulate
A, B = load(sys.argv[1]), load(sys.argv[2])
rng = random.Random(7); bad = collections.Counter()
for rnd in range(8):
    val = {p: rng.getrandbits(256) for p in set(A[0]) | set(B[0])}
    va, vb = simulate(*A, val), simulate(*B, val)
    for o in set(A[1]) & set(B[1]):
        if va.get(o) != vb.get(o): bad[o] += 1
print(len(bad), 'outputs differ on random inputs')
for o, n in sorted(bad.items()): print(o, n)
