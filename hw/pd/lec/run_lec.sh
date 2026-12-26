#!/bin/bash
# Logic equivalence (LEC) of the hardened chip_core against the RTL, in two steps:
#   1. final/nl (synthesis + PnR + CTS + repair + ECOs)  ==  a fresh LibreLane synthesis
#   2. that synthesis  ==  an independent Yosys reference netlist of the same RTL
# Each is combinational: both netlists are cut at matched state elements and the
# logic between them is compared with ABC `cec`. Method and limits:
# reports/lec_ace_hz_16_12_2026/REPORT.md.
#
# Usage: hw/pd/lec/run_lec.sh [repo] [workdir]
#   repo     checkout to check (default: this one); needs final/nl and a synth-only run:
#              cd librelane/classic && SYNTH_ONLY=1 LL=librelane-3.1 ./pnr_slim.sh config_ace_hz.yaml eqsyn
#   workdir  scratch output (default: <repo>/build/lec)
# Env: YOSYS (needs the yosys-slang plugin as SLANG_PLUGIN), YOSYS_ABC, PDK_ROOT,
#      SYN_DIR (default <repo>/librelane/classic/runs/eqsyn_syn/06-yosys-synthesis),
#      MANUAL_PAIRS (default hw/pd/lec/manual_pairs_ace_hz.txt).
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd)
R=$(cd "${1:-$D/../../..}" && pwd)
W=${2:-$R/build/lec}; mkdir -p "$W"; W=$(cd "$W" && pwd)
YOSYS=${YOSYS:-yosys}
SLANG_PLUGIN=${SLANG_PLUGIN:-$HOME/Documents/EDAs/tools/yosys-slang/build/slang.so}
YOSYS_ABC=${YOSYS_ABC:-$(command -v yosys-abc || true)}
REPO=$R; . "$R/hw/pd/pdk.sh" || exit 1   # open_pdks gf180mcuD 354ca965
LIB=${LIB:-$PDK_ROOT/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/gf180mcu_fd_sc_mcu7t5v0__tt_025C_3v30.lib}
SYN_DIR=${SYN_DIR:-$R/librelane/classic/runs/eqsyn_syn/06-yosys-synthesis}
MANUAL_PAIRS=${MANUAL_PAIRS:-$D/manual_pairs_ace_hz.txt}
TOP=grouper_soc_chip_core
for f in "$LIB" "$SLANG_PLUGIN" "$SYN_DIR/$TOP.nl.v" "$R/final/nl/$TOP.nl.v"; do
  [ -f "$f" ] || { echo "missing: $f" >&2; exit 2; }
done
[ -x "$YOSYS_ABC" ] || { echo "yosys-abc not found (set YOSYS_ABC)" >&2; exit 2; }
cd "$W"
# Start clean: a stale BLIF from an earlier run must never reach cec.
rm -f ./*.blif step1.txt step2.txt
cp "$SYN_DIR/$TOP.nl.v" synth.nl.v

flat() {   # cut netlist -> flattened AND graph (constants written out, not -impltf)
  "$YOSYS" -q -p "read_liberty -ignore_miss_func $LIB; read_verilog -sv $1.v; hierarchy -top $TOP; flatten; opt_clean; techmap; opt -fast; abc -g AND; opt_clean; write_blif $2.blif"
}
cec() { "$YOSYS_ABC" -c "cec $1.blif $2.blif" | grep -E 'equivalent|EQUIVALENT'; }
both() {   # flatten two cut netlists in parallel; fail if either does (a bare wait would not)
  flat "$1" "$2" & local a=$!; flat "$3" "$4" & local b=$!
  wait $a || { echo "yosys failed on $1" >&2; exit 1; }
  wait $b || { echo "yosys failed on $3" >&2; exit 1; }
}

echo "== 1. final/nl vs fresh synthesis"
python3 "$D/build_lec.py" synth.nl.v "$R/final/nl/$TOP.nl.v" "$W" $TOP
both gold_cut gold gate_cut gate
cec gold gate | tee step1.txt

echo "== 2. fresh synthesis vs independent RTL reference"
python3 - "$SYN_DIR/config.json" "$R" "$LIB" "$SLANG_PLUGIN" > ref.ys <<'EOF'
import json, sys
cfg, R, L, SL = sys.argv[1:5]
c = json.load(open(cfg))
sr = f'{R}/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1/gf180mcu_ocd_ip_sram__sram1024x8m8wm1__blackbox.v'
d = ' '.join(f'-D {x}' for x in c['VERILOG_DEFINES'])
i = ' '.join(f'-I {x}' for x in c['VERILOG_INCLUDE_DIRS'])
# synthesised per module and flattened afterwards, like LibreLane's deferred_flatten,
# so surviving net names follow the same rules
print(f'''plugin -i {SL}
read_liberty -lib {L}
read_verilog -lib {sr}
read_slang {d} {i} {' '.join(c['SLANG_ARGUMENTS'])} --top {c['DESIGN_NAME']} {' '.join(c['VERILOG_FILES'])}
hierarchy -top {c['DESIGN_NAME']}
synth -top {c['DESIGN_NAME']} -noabc
dffunmap
opt_clean
dfflibmap -liberty {L}
setattr -mod -unset keep_hierarchy *
flatten
opt_clean
write_verilog -noattr ref_rtl.v''')
EOF
"$YOSYS" -q -l ref.log ref.ys > /dev/null 2>&1

cut_rtl() { python3 "$D/build_lec_rtl.py" ref_rtl.v synth.nl.v "$W" $TOP; }
# pair leftovers by simulation signatures until nothing changes
: > pairs.txt
for it in 1 2 3 4 5 6 7 8; do
  EXTRA_PAIRS=pairs.txt SIG_MODE=1 cut_rtl > /dev/null
  [ -s unpaired.txt ] || break
  both ref_cut ref_sig impl_cut impl_sig
  python3 "$D/sig_pair.py" impl_sig.blif ref_sig.blif unpaired.txt > sig.log
  n=$(head -1 sig.log | grep -oE 'pairs: [0-9]+' | grep -oE '[0-9]+')
  echo "  signature round $it: $n new pairs"
  [ "$n" -gt 0 ] || break
  sort -u pairs.txt sig_pairs.txt | grep . > pairs.tmp; mv pairs.tmp pairs.txt
done
cat pairs.txt "$MANUAL_PAIRS" > pairs_all.txt

# a leftover reference flop with reset 0 may be one synthesis proved constant:
# tie it to 0 only after proving D=0 whenever Q=0
EXTRA_PAIRS=pairs_all.txt SIG_MODE=1 cut_rtl > /dev/null
# Joint induction: a flop is tied off once D=0 is proved with its own Q and every flop already
# proved constant held at 0 (all reset to 0), repeated until no new flop is proved.
CONST0=; ASSUME=
for pass in 1 2 3 4; do
 new=0
 while IFS=$'\t' read -r tag inst; do
  case $tag in xr*) ;; *) continue;; esac
  case ",$CONST0," in *",$inst,"*) continue;; esac
  grep -qE "dffrnq_[0-9]+ $inst \(" ref_rtl.v || continue
  if "$YOSYS" -p "read_liberty -ignore_miss_func $LIB; read_verilog -sv ref_cut.v; hierarchy -top $TOP; flatten; opt_clean; techmap; opt -fast; sat $ASSUME -set ${tag}_Q 0 -prove ${tag}_D 0 -verify" 2>&1 | grep -q 'no model found: SUCCESS!'; then
    echo "  $inst: resets to 0 and D=0 whenever Q=0 -> constant 0 (proved), tied off"
    CONST0=$CONST0,$inst; ASSUME="$ASSUME -set ${tag}_Q 0"; new=1
  fi
 done < unpaired.txt
 [ $new = 1 ] || break
done

CONST0=$CONST0 EXTRA_PAIRS=pairs_all.txt cut_rtl | grep -vE 'by register' | tee pairing.txt
both ref_cut ref impl_cut impl
cec ref impl | tee step2.txt

grep -q 'are equivalent' step1.txt && grep -q 'are equivalent' step2.txt && echo "LEC PASS" || { echo "LEC FAIL"; exit 1; }
