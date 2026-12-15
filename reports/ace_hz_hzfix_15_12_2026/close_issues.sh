#!/bin/bash
# Close the GitHub issues that are fixed, waived or no longer apply to the submitted
# layout (ace_hz_hzfix_signoff on main). Needs gh, logged in: gh auth login
# Leaves #1, #2, #3, #5 and #6 (planning / discussion) open.
# Usage: bash close_issues.sh            # dry run: prints what it would do
#        bash close_issues.sh --apply
set -euo pipefail
REPO=Sheffield-Chip-Design-Team/chipathon-2026-grouper
APPLY=${1:-}
KI="docs/system/known-issues.md"
NOTES="reports/ace_hz_hzfix_15_12_2026/NOTES.md"

close() {  # number reason comment
    local n=$1 reason=$2 msg=$3
    if [ "$APPLY" = --apply ]; then
        gh issue close "$n" --repo "$REPO" --reason "$reason" --comment "$msg"
    else
        printf '#%-3s %-12s %s\n' "$n" "$reason" "$msg"
    fi
}

FIXED="Fixed on main, in the submitted layout ace_hz_hzfix_signoff. See $KI (Fixed table)."
close 21 completed "Fixed on main: SPI master supports modes 0 and 3 only. See docs/blocks/spi_m/spec.md."
close 22 completed "Fixed on main; the SPI master block tests pass. See $KI."
close 32 completed "$FIXED"
close 33 completed "$FIXED"
close 38 completed "$FIXED Every GPIO register resets to 0 (GRPR-GPIO-018)."
close 44 completed "$FIXED Commits 052a550, 62d516d; formal 15/15 (job 10425)."
close 45 completed "$FIXED Commit 052a550."
close 46 completed "$FIXED Strap added to ROUTING_OBSTRUCTIONS in config_ace_hz.yaml."
close 47 completed "$FIXED Commit fb66c0c: signoff_eco.sh resumes at OpenROAD.CheckAntennas-1."
close 48 completed "Done: the organisers' project-def-A12/ACE DEF matches ours on all 240 pins (job 10463). See $NOTES."
close 49 completed "Waived for submission: 0 slew/cap violators against the cell libraries' own limits at every corner, timing met. See reports/ace_hz_hzfix_15_12_2026/WAIVER_49_slew_cap.md."
close 50 completed "$FIXED sw/boot/ matches the mask ROM (md5 5c4d4f24); pnr_slim.sh no longer rebuilds the ROM unless REBUILD_ROM=1."
close 51 completed "$FIXED LIB paths use pdk_dir::."
close 52 completed "$FIXED AHB_SPI_S_BASE removed."
close 53 completed "$FIXED A ROM index >= MEM_WORDS returns 0 (GRPR-ROM-003)."

NA="Not planned: this concerns the picorv32 SoC. The submitted chip uses Hazard3, so this code is not on the die."
for n in 17 31 34 35 36 37 39 40 41; do close "$n" "not planned" "$NA"; done
