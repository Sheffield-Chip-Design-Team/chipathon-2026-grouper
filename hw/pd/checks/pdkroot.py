"""Sign-off PDK root for the Python checks; the same rules as hw/pd/pdk.sh.

open_pdks gf180mcuD 354ca965 (the wafer.space template's PDK_COMMIT). PDK_ROOT set: used as
given; unset: the first candidate whose gf180mcuD/SOURCES names the commit. The commit is
checked either way; PDK_ANY=1 accepts another PDK with a warning.
"""
import os
import sys

PDK_COMMIT = os.environ.get("PDK_COMMIT", "354ca965b3ea7bc881dc849e27f00d1e1d7a2376")
PDK = "gf180mcuD"  # fixed: EDAs env.sh exports PDK=sky130A


def _sources(root):
    try:
        with open(os.path.join(root, PDK, "SOURCES")) as f:
            return f.readline().strip()
    except OSError:
        return None


def pdk_root():
    root = os.environ.get("PDK_ROOT")
    if not root:
        here = os.path.dirname(os.path.abspath(__file__))
        repo = os.path.abspath(os.path.join(here, "../../.."))
        for c in (os.path.join(repo, "gf180mcu"), os.path.expanduser("~/.ciel"),
                  os.path.expanduser("~/Documents/EDAs/pdks"), "/foss/pdks"):
            if PDK_COMMIT in (_sources(c) or ""):
                root = c
                break
        else:
            sys.exit(f"pdkroot: no {PDK} at open_pdks {PDK_COMMIT[:8]} found; set PDK_ROOT")
    src = _sources(root) or "no SOURCES file"
    if PDK_COMMIT not in src:
        msg = f"pdkroot: {root}/{PDK} is '{src}', not open_pdks {PDK_COMMIT[:8]}"
        if not os.environ.get("PDK_ANY"):
            sys.exit(msg + "; set PDK_ROOT, or PDK_ANY=1 to accept it")
        print("WARNING: " + msg + " (PDK_ANY set)", file=sys.stderr)
    return root
