---
title: "CTS and diode-placement lessons"
---

The December 16 experiments compared CTS area on main `aa06178`, then verified a preventive diode-placement fix. The flow safeguards are ported to `a2069aa`; the smaller-clock-buffer recipes remain experimental.

`pnr_slim.sh` and `pnr_icg.sh` patch private LibreLane scripts to reserve hard placement keepouts around actual Metal2 power/ground stripes and via landings, expanded by 0.6 um. Existing fixed macro, tap and endcap footprints are excluded from the blockages because they already occupy those sites. The diode check still uses the complete power envelope.

The diode input is Metal1; its Metal2 access landing caused the rail short. Routing obstructions alone did not prevent insertion at those positions. The guard checks diode input envelopes before routing, after antenna insertion and at final detailed route. Routing an old placement checkpoint without the keepouts now fails explicitly: restart at global placement or earlier. Use the wrappers to install the guard; a direct LibreLane invocation skips the private script patches.

Two full-flow trials with this guard had zero routing DRC, zero Magic DRC, zero LVS errors and zero diode/power overlaps. Both still failed timing, and the clkbuf_4 trial retained one antenna violation. Those physical results belong to the original trial revision, not to a newly signed-off current-main build. KLayout DRC was unavailable/skipped and is not claimed as a pass.

| Experimental recipe | Standard-cell area | Route DRC / LVS errors | SS setup at 10 MHz | Worst hold |
| --- | ---: | ---: | ---: | ---: |
| clkbuf_8, cap derate 5, 40 sinks / 120 um, dummy loads off | 806,205 um² | 0 / 0 | -14.943 ns | -0.578 ns |
| clkbuf_4, cap derate 100, 40 sinks / 120 um, dummy loads off | 814,305 um² | 0 / 0 | -17.772 ns | -1.092 ns |

Sink cap derate is the CTS buffer-selection control; it is unrelated to STA early/late timing derates. The clkbuf_8 recipe saved 4.31% standard-cell area against the matched 842,496 um² fresh baseline after adding the diode guard. Savings against the 908,925 um² final layout also include differences in the final ECO chain, so they cannot all be credited to CTS. Hold/clock-distribution closure is needed before promoting either CTS recipe. Main's default CTS settings and committed final views are retained.

The user specified a 3.3 V nominal, room-temperature demonstration and allowed slower SS operation. STA-only rechecks demonstrated nominal 10 MHz setup slack of +26.297 / +26.268 ns and SS (3.0 V / 125 C) setup slack at 8 MHz of +10.057 / +7.228 ns for the two layouts. Hold and transition checks are independent of that frequency reduction. The 8 MHz SS target is an experimental operating-point choice; main's signoff clock target is retained.

## Timing derates

The former SDC expression used integer division: with `TIME_DERATING_CONSTRAINT=5`, Tcl evaluated `5 / 100` as zero. Its log said 5% but it applied unity early and late factors. The corrected braced expressions use `100.0`, giving 0.95 / 1.05 for 5%. Zero still gives unity factors; fractional inputs are supported. Run `python3 librelane/classic/scripts/test_timing_derate.py` to exercise the actual SDC commands with Tcl.

Correcting this adds the intended margin; it does not relax the SS corner. On the routed clkbuf_8 trial at 10 MHz, an STA-only test applying 0.95 / 1.05 changed SS setup from -14.943 to -21.211 ns and SS hold from -0.578 to -1.979 ns. The trial table and split-speed figures above describe the historical unity-derate results. Previously committed signoff metrics are historical measurements and are not silently reclassified as passing the corrected margin. New timing closure must use the intended derate policy explicitly.

## Evidence

The original sweep project is `/srv/eda/designs/timothyn-dev/grouper-cts-overnight-20261216` (prior candidates 10512 and 10514). Diode-guard reruns are jobs 10548 and 10549 in project `grouper-diode-guard-20261216`. The known-short regression is job 10547; the idempotent guard rejects ANTENNA_295 and 12 other potentially unsafe diode pins in the old failing ODB. Split-speed and margin diagnostics are job 10558 in project `grouper-ss-audit-20261216`.

Current main changes the template path to the organisers' `A12_ACE.def`. A semantic comparison against the old placeholder finds the same 240 pins, directions, nets and geometry; only pin ordering differs. Current-main placement validation re-applies the current template from a pre-template state and uses the corrected SDC. This is a placement preflight, not a new full-flow timing/LVS signoff. See the associated report for the job and outcome.

## Run either current-main CTS profile

Within a scheduler job using the chipathon26 image:

```sh
bash librelane/classic/pnr_cts_trial.sh s8 ace_hz_cts_s8
bash librelane/classic/pnr_cts_trial.sh s4 ace_hz_cts_s4
```

Each command generates an ignored `config_cts_trial_*.yaml` beside the current `config_ace_hz.yaml`, preserving its `dir::` paths and overriding only sink max-cap derate, sink clustering size and diameter. `s8` uses 5 / 40 / 120; `s4` uses 100 / 40 / 120. The wrapper sets `GROUPER_CTS_NO_DUMMY_LOADS=1`, so both profiles explicitly disable dummy clock loads in the private CTS script while retaining gated-clock tree discovery and the diode guard. Calling the normal wrapper without this switch retains main's existing dummy-load policy.

`PREPARE_ONLY=1` generates a profile for inspection without running synthesis or PNR. A read-only `/foss/designs` source is copied to `/foss/runs` first. Generated configs should be regenerated after changes to the base config rather than edited or committed as independent floorplans. The profile wrapper runs the normal synthesis/tie-off/PNR sequence; use scheduler CPU limits/LibreLane `--jobs` consistent with the job allocation.

The profile mechanism is opt-in: the default ACE config, committed final views and default clock requirements are retained. Jobs 10564 / 10565 validate these profiles from the shared current-main detailed placement of job 10560, with corrected 0.95 / 1.05 timing derates. Their results are recorded separately from the earlier unity-derate trials.

The current-main full-flow measurements are complete: the matched baseline is 851,812 um², s8 is 816,127 um² (4.19% saving), and s4 is 825,586 um² (3.08%). All three pass route DRC, Magic DRC and LVS, with zero diode/power overlaps. Both profiles pass setup at nominal 10 MHz and SS 8 MHz, but all three still fail hold; s8 also has three antenna nets. [Current-main trial results](../../reports/pnr_main_lessons_2026-12-16/cts_trials/README.md) record the raw exits, full timing and ECO limitations.
