#!/bin/bash
# Gate-level boot test of final/nl under OSS CVC (Tachyon), with the full SDF.
#
#   hw/pd/gl/cvc/run_cvc.sh [zd|max_ss_125C_3v00|min_ff_n40C_3v60|neg|badsdf] ...
#
# zd   zero delay (compiled mode)
# <corner>  full SDF of that corner (interpreted mode: compiled mode fails to
#      link with wire delays, a CVC bug). Wire (INTERCONNECT) delays and the
#      SRAM's per-bit CLK->Q arcs are kept; Icarus drops both.
# neg  negative control: max_ss SDF with a 20 ns clock. Must report timing
#      violations and fail, or the checks are not live.
# badsdf  negative control: the max_ss SDF cut off halfway. check_sdf_complete.py
#      must reject it (CVC itself reads a cut-off file without an error), or a
#      truncated annotation could pass unnoticed.
#
# A run passes only if the simulator exits 0, prints PASS and no FAIL, reports
# no timing violation and no error, and its SDF diagnostics match
# sdf_allowlist.txt exactly (every listed one, with its count, and nothing
# else). Each SDF run must also print CVC's annotation summary line.
#
# Needs the pqc-cvc:7.00c image (~/Documents/EDAs/tools/cvc/Dockerfile) and the
# GF180 cell models that hw/pd/gl/prep_cells.sh writes.
set -u
G=$(cd "$(dirname "$0")/../../../.." && pwd)
O=$G/build/cvc; mkdir -p "$O"; cd "$O" || exit 1
# GF180 PDK: open_pdks gf180mcuD 354ca965 through hw/pd/pdk.sh (CVC_PDK_ROOT or PDK_ROOT to pick one).
[ -n "${CVC_PDK_ROOT:-}" ] && export PDK_ROOT=$CVC_PDK_ROOT
REPO=$G; . "$G/hw/pd/pdk.sh" || exit 1
# Rebuild the cell models when the PDK they came from changes.
PDK_SRC=$(head -1 "$PDK_ROOT/$PDK/SOURCES")
if [ ! -s gf180mcu_cells.v ] || [ "$(cat gf180mcu_cells.pdk 2>/dev/null)" != "$PDK_SRC" ]; then
    rm -f gf180mcu_cells.v; "$G/hw/pd/gl/prep_cells.sh" "$O" || exit 1; echo "$PDK_SRC" > gf180mcu_cells.pdk
fi
# Two changes to a copy of the SRAM model (the committed model is untouched):
#  - it uses its specparam Tdly outside the specify block, which CVC (strict
#    Verilog-2001) refuses. Tdly is 100 in every corner;
#  - its specify block checks A[9] hold but not A[9] setup, so the SDF's A[9]
#    SETUP entries had nothing to annotate. Add the two missing checks, as for
#    A[0..8].
awk 'NR>365 {gsub(/#Tdly/,"#100")} {print}
     /\$setup \(posedge A\[8\],/ {print "  $setup (posedge A[9],  posedge CLK &&& cen_flag, tas, ntf_tas);"}
     /\$setup \(negedge A\[8\],/ {print "  $setup (negedge A[9],  posedge CLK &&& cen_flag, tas, ntf_tas);"}' \
    "$G/hw/pd/gl/gf180mcu_ocd_ip_sram_1024x8m8wm1_gl_model.v" > sram_cvc.v
[ "$(grep -c 'setup (.*A\[9\]' sram_cvc.v)" -eq 2 ] || { echo "sram_cvc.v: A[9] setup patch did not apply"; exit 1; }
CVC() { docker run --rm --platform linux/amd64 -v "$G:$G" -w "$O" pqc-cvc:7.00c "$@"; }
SRC=(gf180mcu_cells.v "$G/hw/pd/gl/gf180mcu_rst_buf_gl_model.v")
rc=0
for run in "${@:-zd max_ss_125C_3v00 min_ff_n40C_3v60 neg badsdf}"; do
 for r in $run; do
  case $r in
    zd)
      CVC +define+FUNCTIONAL +define+UNIT_DELAY=#0 -o tb_zd "${SRC[@]}" "$G/hw/pd/gl/sram1024x8_zero_delay_model.v" \
          "$G/final/nl/grouper_soc_chip_core.nl.v" "$G/hw/pd/gl/cvc/tb_boot_cvc.v" > zd_compile.log 2>&1 &&
      docker run --rm --platform linux/amd64 -v "$G:$G" -w "$O" --entrypoint ./tb_zd pqc-cvc:7.00c > zd_run.log 2>&1 ;;
    *)
      c=$r; extra=(); [ "$r" = neg ] && { c=max_ss_125C_3v00; extra=(+define+CLK_NS_OVERRIDE=20 +define+STOP_NS=200000); }
      [ "$r" = badsdf ] && c=max_ss_125C_3v00
      # The SRAM model's own setup/hold limits are min:typ:max specparams (CVC rejects
      # the SDF's SRAM TIMINGCHECKs), and CVC picks typ by default: select the corner.
      case $c in max_*) extra+=(+maxdelays) ;; min_*) extra+=(+mindelays) ;; *) extra+=(+typdelays) ;; esac
      python3 -I "$G/hw/pd/gl/cvc/prep_sdf_netlist.py" "$G/final/nl/grouper_soc_chip_core.nl.v" \
          "$G/final/sdf/$c/grouper_soc_chip_core__$c.sdf" netlist_cvc.v "$c.sdf" >/dev/null || exit 1
      sdf=$c.sdf
      if [ "$r" = badsdf ]; then sdf=badsdf.sdf; head -n $(( $(wc -l < "$c.sdf") / 2 )) "$c.sdf" > "$sdf"; fi
      # CVC reads a cut-off SDF without complaint, so the file is checked for completeness first.
      python3 -I "$G/hw/pd/gl/cvc/check_sdf_complete.py" netlist_cvc.v "$sdf" > "${r}_sdfcheck.log" 2>&1; sdfok=$?
      CVC +interp "+define+SDF_FILE=\"$O/$sdf\"" ${extra[@]+"${extra[@]}"} "${SRC[@]}" sram_cvc.v netlist_cvc.v \
          "$G/hw/pd/gl/cvc/tb_boot_cvc.v" > "${r}_run.log" 2>&1 ;;
  esac
  simrc=$?
  log=${r}_run.log
  pass=$(grep -c '^PASS' "$log"); fail=$(grep -c '^FAIL' "$log"); viol=$(grep -ci 'timing violation' "$log")
  errs=$(cat ${r}_compile.log "$log" 2>/dev/null | grep -oE 'There were [0-9]+ error' | grep -oE '[0-9]+' | sort -n | tail -1)
  why=()
  [ "$simrc" -eq 0 ] || why+=("simulator exit $simrc")
  [ "$pass" -eq 1 ] || why+=("PASS lines $pass")
  [ "$fail" -eq 0 ] || why+=("FAIL lines $fail")
  [ "${errs:-1}" -eq 0 ] || why+=("simulator errors ${errs:-unreported}")
  [ "$viol" -eq 0 ] || why+=("timing violations $viol")
  if [ "$r" != zd ]; then
    [ "${sdfok:-1}" -eq 0 ] || why+=("$(head -1 "${r}_sdfcheck.log" | cut -c1-110)")
    nsdf=$(grep -oE '[0-9]+ SDF errors during' "$log" | grep -oE '^[0-9]+' | head -1)
    nwant=$(grep -v '^#' "$G/hw/pd/gl/cvc/sdf_allowlist.txt" | awk -F'\t' '{n+=$1} END {print n+0}')
    [ "${nsdf:-0}" -eq "$nwant" ] || why+=("annotation summary ${nsdf:-absent} SDF errors, expected $nwant")
    got=$(grep 'ERROR\*\*' "$log" | grep '\.sdf(' | sed -E 's/^\*\*[^ ]*\.sdf\([0-9]+\) //' | sort | uniq -c | awk '{n=$1; $1=""; sub(/^ /,""); print n "\t" $0}')
    want=$(grep -v '^#' "$G/hw/pd/gl/cvc/sdf_allowlist.txt" | sort)
    [ "$(printf '%s\n' "$got" | sort)" = "$want" ] || why+=("SDF diagnostics differ from sdf_allowlist.txt")
  fi
  echo "$r: $(grep -E '^(PASS|FAIL)' "$log" | head -1) | timing violations $viol | ${why[*]:-clean}"
  case $r in
    neg) [ "$viol" -gt 0 ] || { echo "$r: negative control was accepted (no timing violation at 20 ns)"; rc=1; } ;;
    badsdf) [ "${sdfok:-0}" -ne 0 ] || { echo "$r: negative control was accepted (the cut-off SDF passed the completeness check)"; rc=1; } ;;
    *) [ ${#why[@]} -eq 0 ] || rc=1 ;;
  esac
 done
done
exit $rc
