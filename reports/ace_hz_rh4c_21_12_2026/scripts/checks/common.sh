#!/bin/bash
# Shared setup of the rh4c check runners. Sourced by every script in this folder.
#   G     repo root                    CD   this folder
#   F     the layout's views (default: the rh4c sign-off run's final/; FINAL overrides, e.g. $G/final)
#   W     output folder, default $G/build/rh4c_checks (CHECK_OUT overrides)
#   VIEW  a repo view whose final/ is F, for the scripts that take a checkout (LEC, derate, CDC)
CD=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); G=$(cd "$CD/../../../.." && pwd)
EDAS=${EDAS:-$HOME/Documents/EDAs}; source $EDAS/env.sh >/dev/null 2>&1
REPO=$G; . $G/hw/pd/pdk.sh || exit 1
SIGN=$G/build/pnr_rh4/signoff-ace_hz_rh4c/grouper/librelane/classic/runs/ace_hz_rh4c
F=${FINAL:-$SIGN/final}; W=${CHECK_OUT:-$G/build/rh4c_checks}; mkdir -p $W
TOP=grouper_soc_chip_core
[ -s $F/nl/$TOP.nl.v ] || { echo "no layout views in $F"; exit 1; }
SC=$PDK_ROOT/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/gf180mcu_fd_sc_mcu7t5v0
SRAM=$G/ip/gf180mcu_ocd_ip_sram/cells/gf180mcu_ocd_ip_sram__sram1024x8m8wm1/gf180mcu_ocd_ip_sram__sram1024x8m8wm1
mkview() {   # symlink view of the repo with final/ -> $F
  VIEW=$W/view; rm -rf $VIEW; mkdir -p $VIEW
  for e in $G/* $G/.gitmodules; do [ "$(basename $e)" = final ] || ln -s $e $VIEW/; done
  ln -s $F $VIEW/final
}
