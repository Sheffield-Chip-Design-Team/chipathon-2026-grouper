#!/bin/bash
# Dynamic supply droop and the hold bound under it, on the rh4c views.
# Needs the EM solves of ir_em.sh (build/em_rh4c_*_ns). Output: $W/dynir.
source "$(dirname "$0")/../common.sh"; D=$W/dynir; mkdir -p $D; DD=$CD/dynir; cd $G
export F SC SRAM OUT=$D
sta() { LIBC=$1 RC=$2 TAG=${4:-} openroad -exit -no_splash $DD/$3.tcl > $D/$3_${4:-$1}.log 2>&1 || { echo "$3 $1 failed"; exit 1; }; }
sta ff_n40C_3v60 min win ff; sta ss_125C_3v00 max win ss
sta ff_n40C_3v60 min sramclk; sta ss_125C_3v00 max sramclk
sta ff_n40C_3v60 min holdj
grep SRAMCLK $D/sramclk_ff_n40C_3v60.log > $D/sramclk_ff.txt; grep SRAMCLK $D/sramclk_ss_125C_3v00.log > $D/sramclk_ss.txt
python3 - $D <<'P'
import csv, json, sys
D = sys.argv[1]
for c in ("ff", "ss"):       # an SRAM switches at its CLK arrival
    clk = {}
    for l in open(f"{D}/sramclk_{c}.txt"):
        t = l.split(); clk[int(t[1].split("gen_sram[")[1][0])] = float(t[2])
    r = list(csv.DictReader(open(f"{D}/win_{c}.csv"))); n = 0
    for w in r:
        if "sram" in w["master"]:
            w["tmin"] = str(clk[int(w["name"].replace("\\", "").split("gen_sram[")[1][0])]); n += 1
    wr = csv.DictWriter(open(f"{D}/win_{c}_sram.csv", "w"), fieldnames=r[0].keys()); wr.writeheader(); wr.writerows(r)
    print(c, n, "SRAM windows from CLK arrival")
s = set()
for chk in json.load(open(f"{D}/hold.json"))["checks"]:
    for k in ("source_clock_path", "source_path", "target_clock_path"):
        s.update(p["instance"] for p in chk.get(k) or [] if p["instance"])
open(f"{D}/probe.txt", "w").write("\n".join(sorted(s)) + "\n"); print(len(s), "instances to probe")
P
python3 $DD/netcap.py $F/spef/min/$TOP.min.spef ${SC}__ff_n40C_3v60.lib ${SRAM}__ff_n40C_3v60.lib $D/netcap_min.csv || exit 1
( cd hw/pd/checks && python3 dyn_ir_fit.py $D/vfit.json ) || exit 1
for run in "b0_stress ff" "b0_ram ff" "b1_stress_w100 ff" "b0_stress ss" "b1_stress_w100 ss"; do set -- $run; echo "##### $1 windows $2"
  python3 hw/pd/checks/dyn_ir.py build/em_rh4c_${1}_ns $D/win_${2}_sram.csv --netcap $D/netcap_min.csv --nwell-std 161 --nwell-sram 127 --probe $D/probe.txt --out $D/${2}_$1 2>&1 | grep -E 'probing|static check|dynamic|wrote'
done
rc=0
for c in b0_ram b0_stress b1_stress_w100; do for k in 1 2; do printf "%s x%s: " $c $k
  python3 hw/pd/checks/dyn_ir_hold.py $D/hold.json $D/ff_${c}_probe.npz $D/vfit.json --sram-trace $D/ff_${c}_trace.csv --scale $k --top 1 > $D/hold_${c}_x$k.txt 2>&1 || rc=1
  grep -E 'worst hold slack' $D/hold_${c}_x$k.txt | tr '\n' ' '; grep RESULT $D/hold_${c}_x$k.txt; done; done
exit $rc
