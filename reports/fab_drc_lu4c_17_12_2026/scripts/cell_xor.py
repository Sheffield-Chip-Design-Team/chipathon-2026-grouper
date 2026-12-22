# KLayout: XOR one cell of two GDS files on COMP, poly, contact, NWELL, N+/P+, Metal1-5 and Via1-4 (um^2 per layer).
#   klayout -z -r cell_xor.py -rd a=<gds> -rd acell=<cell> -rd b=<gds> -rd bcell=<cell>
import pya
L = (21, 22, 30, 31, 32, 33, 34, 35, 36, 38, 42, 40, 46, 41, 81)
def load(path, cell):
    ly = pya.Layout(); ly.read(path); c = ly.cell(cell)
    r = {}
    for l in L:   # merged() copies the shapes out: a lazy Region reads as empty once ly is freed
        i = ly.find_layer(l, 0); r[l] = pya.Region(c.begin_shapes_rec(i)).merged() if i is not None else pya.Region()
    assert not any(r[l].is_empty() for l in (21, 22, 30, 34)), "no shapes read from " + path
    return ly.dbu, r
da, A = load(a, acell); db_, B = load(b, bcell)
assert da == db_, "different database units"
bad = []
for l in L:
    x = A[l] ^ B[l]
    if not x.is_empty(): bad.append("%d/0: %.1f um2 in %s" % (l, x.area() * da * da, x.bbox().to_dtype(da)))
print("XOR", "identical" if not bad else "; ".join(bad))
