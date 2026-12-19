#!/bin/bash
# Gate-level boot test of final/nl under OSS CVC (Tachyon), with the full SDF.
#
#   hw/pd/gl/cvc/run_cvc.sh [zd|max_ss_125C_3v00|min_ff_n40C_3v60|neg] ...
#
# zd   zero delay (compiled mode)
# <corner>  full SDF of that corner (interpreted mode: compiled mode fails to
#      link with wire delays, a CVC bug). Wire (INTERCONNECT) delays and the
#      SRAM's per-bit CLK->Q arcs are kept; Icarus drops both.
# neg  negative control: max_ss SDF with a 20 ns clock. Must report timing
#      violations and fail, or the checks are not live.
#
# Needs the pqc-cvc:7.00c image (~/Documents/EDAs/tools/cvc/Dockerfile) and the
# GF180 cell models that hw/pd/gl/prep_cells.sh writes.
set -u
G=$(cd "$(dirname "$0")/../../../.." && pwd)
O=$G/build/cvc; mkdir -p "$O"; cd "$O" || exit 1
# GF180 PDK: ./gf180mcu next to the main checkout unless PDK_ROOT/PDK say otherwise.
export PDK_ROOT=${CVC_PDK_ROOT:-$(cd "$G/../../.." && pwd)/gf180mcu} PDK=gf180mcuD
[ -s gf180mcu_cells.v ] || "$G/hw/pd/gl/prep_cells.sh" "$O" || exit 1
# The SRAM model uses its specparam Tdly outside the specify block; CVC
# (strict Verilog-2001) refuses. Tdly is 100 in every corner.
awk 'NR>365 {gsub(/#Tdly/,"#100")} {print}' "$G/hw/pd/gl/gf180mcu_ocd_ip_sram_1024x8m8wm1_gl_model.v" > sram_cvc.v
CVC() { docker run --rm --platform linux/amd64 -v "$G:$G" -w "$O" pqc-cvc:7.00c "$@"; }
SRC=(gf180mcu_cells.v "$G/hw/pd/gl/gf180mcu_rst_buf_gl_model.v")
rc=0
for run in "${@:-zd max_ss_125C_3v00 min_ff_n40C_3v60 neg}"; do
 for r in $run; do
  case $r in
    zd)
      CVC +define+FUNCTIONAL +define+UNIT_DELAY=#0 -o tb_zd "${SRC[@]}" "$G/hw/pd/gl/sram1024x8_zero_delay_model.v" \
          "$G/final/nl/grouper_soc_chip_core.nl.v" "$G/hw/pd/gl/cvc/tb_boot_cvc.v" > zd_compile.log 2>&1 &&
      docker run --rm --platform linux/amd64 -v "$G:$G" -w "$O" --entrypoint ./tb_zd pqc-cvc:7.00c > zd_run.log 2>&1 ;;
    *)
      c=$r; extra=(); [ "$r" = neg ] && { c=max_ss_125C_3v00; extra=(+define+CLK_NS_OVERRIDE=20 +define+STOP_NS=200000); }
      # The SRAM model's own setup/hold limits are min:typ:max specparams (CVC rejects
      # the SDF's SRAM TIMINGCHECKs), and CVC picks typ by default: select the corner.
      case $c in max_*) extra+=(+maxdelays) ;; min_*) extra+=(+mindelays) ;; *) extra+=(+typdelays) ;; esac
      python3 -I "$G/hw/pd/gl/cvc/prep_sdf_netlist.py" "$G/final/nl/grouper_soc_chip_core.nl.v" \
          "$G/final/sdf/$c/grouper_soc_chip_core__$c.sdf" netlist_cvc.v "$c.sdf" >/dev/null || exit 1
      CVC +interp "+define+SDF_FILE=\"$O/$c.sdf\"" ${extra[@]+"${extra[@]}"} "${SRC[@]}" sram_cvc.v netlist_cvc.v \
          "$G/hw/pd/gl/cvc/tb_boot_cvc.v" > "${r}_run.log" 2>&1 ;;
  esac
  log=${r}_run.log
  pass=$(grep -c '^PASS' "$log"); viol=$(grep -ci 'timing violation' "$log")
  sdferr=$(grep -oE '[0-9]+ SDF errors' "$log" | head -1)
  echo "$r: $(grep -E '^(PASS|FAIL)' "$log" | head -1) | timing violations $viol | ${sdferr:-0 SDF errors}"
  if [ "$r" = neg ]; then [ "$viol" -gt 0 ] && [ "$pass" -eq 0 ] || rc=1; else [ "$pass" -eq 1 ] && [ "$viol" -eq 0 ] || rc=1; fi
 done
done
exit $rc
