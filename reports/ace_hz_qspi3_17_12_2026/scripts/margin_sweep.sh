#!/bin/bash
# Step the post-GRT repair margin down until the base run gets past
# OpenROAD.RepairDesignPostGRT legalisation. One local commit per step.
G=/Users/el1mre/Documents/Grouper/build/wt/qspi-int; K=$G/build/pnr_qspi3; cd $G
for m in ${MARGINS:-25 22 20}; do
  sed -i '' -E "s/^GRT_DESIGN_REPAIR_MAX_SLEW_PCT: [0-9]+ .*/GRT_DESIGN_REPAIR_MAX_SLEW_PCT: $m   # 30 -> $m (ace_hz_qspi3): at 30 the SPI-fix netlist left 7 overlaps after post-GRT repair (DPL-0033, 86.2 %)/; s/^GRT_DESIGN_REPAIR_MAX_CAP_PCT: [0-9]+ .*/GRT_DESIGN_REPAIR_MAX_CAP_PCT: $m   # 30 -> $m, with the slew margin/" librelane/classic/config_ace_hz.yaml
  git add librelane/classic/config_ace_hz.yaml && git commit -q -m "config_ace_hz: post-GRT repair margin $m %" || exit 1
  echo "===== margin $m: $(git log --oneline -1)"
  bash $K/00_base.sh > $K/base_m$m.log 2>&1; rc=$?
  R=$G/librelane/classic/runs/ace_hz_qspi3; L=$(ls $R/*-openroad-repairdesignpostgrt/*.log 2>/dev/null | head -1)
  echo "rc=$rc; repair: $(grep -hE 'RSZ-003[46]|RSZ-0038|DPL-0009|Overlap check' $L | sed 's/.*\] //' | tr '\n' ';')"
  if ls -d $R/*-openroad-detailedrouting >/dev/null 2>&1; then echo "routed at margin $m: $(tail -2 $K/base_m$m.log | head -1 | cut -c1-100)"; exit 0; fi
done
echo "no margin passed"; exit 1
