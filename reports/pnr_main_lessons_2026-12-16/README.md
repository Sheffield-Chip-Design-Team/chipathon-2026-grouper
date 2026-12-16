# PNR lessons ported to current main

Base: origin/main a2069aa (organisers' ACE template cleanup). Branch: codex/grouper-main-pnr-lessons.

The production changes are the geometry-driven diode/PDN placement guard, installed by both PNR wrappers in private LibreLane script copies, and the independent correction to integer percentage arithmetic in the SDC. Main's CTS settings, clock period, RTL, SRAM count, template and final/ artifacts are retained. The CTS recipes and slower SS operating target are documented as experiments in [the flow lessons](../../docs/guide/pnr-lessons.md).

## Validation

* Current-main placement preflight: SGE job 10560, chipathon26 image, seven CPUs / 12 GiB, exit 0. Started from the frozen pre-template state of job 10481, reapplied current main's template and continued through global placement, post-GPL repair and legal detailed placement. The output SDC contains early 0.9500 and late 1.0500. The guard reserved 32 power envelopes as 737 blockages excluding fixed cells. Placement legality passed.
* The old placeholder and current organisers' template have identical semantic definitions for all 240 pins. Only pin ordering differs. RTL and macro parameters did not change between the frozen sweep revision and a2069aa; cached pinned Hazard3/SRAM/picorv32 inputs were reused. The preflight source snapshot uses the current-main config and ported scripts.
* Tcl regression executes the actual SDC early/late commands with 0, 5, 5.0 and 2.5 percent inputs; all pass. Both wrapper shell syntax checks pass. Installing the main-ported guard into fresh actual LibreLane scripts changes all three intended scripts; a second installation is byte-for-byte idempotent.
* Full routed diode validation already completed on trial jobs 10548 / 10549: route DRC 0, Magic DRC 0, LVS errors 0, unsafe diode pins 0. These are historical trial-revision measurements with unity timing derates. They are not new current-main signoff results.
* STA-only job 10558 reproduced the routed reference, quantified uncertainty/RC/clock/derate sensitivities and verified 8 MHz SS setup on both trial layouts. Individual analysis steps exited zero; this does not mean hold/signoff passes.

## Limitations

The new current-main validation ends at placement. No new routed layout or signed-off replacement for final/ is claimed. Correcting the intended 5% timing derates tightens timing and requires new closure, rather than upgrading the historical pass. The experimental layouts retain hold and transition violations, and s4 retains one antenna violation. KLayout DRC was skipped/unavailable in the historical runs.

The archived metrics and placement proof separate these scopes. Inputs and job outputs are retained in NFS projects grouper-main-lessons-20261216, grouper-diode-guard-20261216 and grouper-ss-audit-20261216.

## Subsequent optimization trials

Both opt-in profiles are implemented and full-flow tested in commit d6e7c71, with a matched baseline under the same corrected margins. See [CTS trial results](cts_trials/README.md). These later measurements extend the placement-only validation above; they still require hold ECOs before a new final layout can be selected.
