#!/bin/bash
# Stage 6 (rh4c): two buf_4 on the instruction-decoder nets over 4 ns slew, six dlyb_1 on the
# thinnest min_ff hold endpoints. Input: the rh4b layout ($O/sramb1). Output: $O/h1.
source "$(dirname "$0")/env_hdr.sh"
NAME=h1 CH=$SD/h1_changes.tcl IN=$O/sramb1/grouper_soc_chip_core.odb VICTIMS=$SD/h1_novictims.txt GAP_RADIUS_UM=90 bash $SD/run.sh
grep -E '^\[G3\]|skip|ANT-000' $O/h1/apply.log | cut -c1-200 | tail -15
