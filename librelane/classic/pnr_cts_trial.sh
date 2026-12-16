#!/bin/bash
# Opt-in current-main CTS candidates; retain normal PNR safeguards and signoff checks.
set -euo pipefail
PROFILE=${1:?usage: pnr_cts_trial.sh s8|s4 [run-tag]}
case "$PROFILE" in s8|s4) ;; *) echo "unknown CTS profile: $PROFILE" >&2; exit 2 ;; esac
TAG=${2:-ace_hz_cts_$PROFILE}
[[ $TAG =~ ^[A-Za-z0-9_-]+$ ]] || { echo "run tag must contain only letters, digits, underscore or hyphen" >&2; exit 2; }
SRC=${SRC:-$(cd "$(dirname "$0")/../.." && pwd)}
if [[ $SRC == /foss/designs/* ]]; then
    WORK=$(mktemp -d "/foss/runs/cts-${JOB_ID:-manual}-XXXXXX")
    cp -a "$SRC" "$WORK/grouper"
    SRC=$WORK/grouper
fi
CFG=config_cts_trial_${PROFILE}_${TAG}.yaml
python3 "$SRC/librelane/classic/scripts/make_cts_trial.py" "$PROFILE" \
    --base "$SRC/librelane/classic/config_ace_hz.yaml" \
    --output "$SRC/librelane/classic/$CFG"
if [ "${PREPARE_ONLY:-0}" = 1 ]; then exit 0; fi
export SRC GROUPER_CTS_NO_DUMMY_LOADS=1
exec bash "$SRC/librelane/classic/pnr_slim.sh" "$CFG" "$TAG"
