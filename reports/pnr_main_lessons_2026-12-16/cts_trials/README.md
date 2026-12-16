# Current-main CTS optimization trials

Base: origin/main a2069aa. Implementation: d6e7c71 on codex/grouper-main-pnr-lessons (includes the independently committed diode guard and timing-derate correction). All three cases share job 10560's detailed placement, eight SRAMs, current ACE template and 0.95 / 1.05 early/late timing derates. No RTL or synthesis settings changed. The baseline keeps main's CTS settings, including dummy loads; the two profiles override sink max-cap derate, clustering size/diameter and disable dummy loads. All jobs reserve seven CPUs and 12 GiB on chipathon26.

The default recipe is retained. Profiles are opt-in through `bash librelane/classic/pnr_cts_trial.sh s8 <tag>` or `s4 <tag>`. The wrapper derives settings from the current base config rather than copying an old floorplan. `PREPARE_ONLY=1` generates the profile without running PNR. The normal wrapper retains main's default dummy-load policy unless the trial switch is explicitly set.

## Area and physical checks

| Profile / job | Stdcell area (um²) | Saving vs matched baseline | Core utilisation | Dummy loads at CTS | Route DRC | Magic DRC | LVS errors | Antenna nets |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| baseline / 10566 | 851,812 | 0.00% | 83.04% | 420 | 0 | 0 | 0 | 0 |
| s8 / 10564 | 816,127 | 4.19% | 81.62% | 0 | 0 | 0 | 0 | 3 |
| s4 / 10565 | 825,586 | 3.08% | 82.00% | 0 | 0 | 0 | 0 | 0 |

Every diode guard check passes in all three cases, including post-route insertion and final detailed routing. Utilisation excludes filler cells and includes SRAMs. No manual timing or antenna ECO was applied. The old 842,496 um² overnight baseline used unity timing derates, so it is not the matched baseline for this comparison. No comparison here claims that all differences against main/final are CTS savings.

## Extracted timing

| Profile | TT setup at 10 MHz | SS setup at 10 MHz | SS setup at 8 MHz | TT hold | FF hold | SS hold |
|---|---:|---:|---:|---:|---:|---:|
| baseline | +26.1794 ns | -21.1680 ns | +3.8320 ns | -1.5675 ns | -0.9713 ns | -3.0190 ns |
| s8 | +26.6042 ns | -22.0379 ns | +2.9621 ns | -0.5641 ns | -0.4084 ns | -1.0500 ns |
| s4 | +26.2283 ns | -24.4768 ns | +0.5232 ns | -1.5480 ns | -0.9306 ns | -3.0837 ns |

All raw full flows completed through report-manufacturability but exit 2 due to hold failures. Each separate 8 MHz SS recheck completed with the same routed netlist, extracted parasitics and corrected timing derates; it does not replace the raw 10 MHz flow result. The user's operating target is a nominal 3.3 V room-temperature demonstration, with slower SS operation accepted. Setup passes at nominal 10 MHz and at SS 8 MHz for all three. Hold is independent of frequency and still needs repair. These are candidates, not replacements for committed final/.

S8 is the strongest area/hold candidate: it saves about 4.19% standard-cell area and improves worst hold by about 1.97 ns against the matched baseline, although hold remains negative. Its three antenna nets need targeted repair. S4 saves about 3.08% and has zero antenna violations, but has substantially worse hold and only about 0.52 ns SS setup headroom at 8 MHz. Apply and revalidate the necessary ECOs before selecting a new final layout. Further buffers/diodes may reduce the measured area saving.

KLayout DRC is unavailable/skipped in this image/PDK flow and is not claimed as a pass. PDN bridge postprocessing is skipped for nonzero raw exits, as in the normal wrapper; checks above describe the ordinary macro outputs. No new bridged GDS or full signoff is claimed.

## Verification and reproduction

Three CTS/profile regressions passed: default dummy-load policy is retained, the opt-in Tcl flag executes once and remains idempotent, and both generated profiles preserve every other base setting. The derate regression passes for zero, integer, float and fractional input percentages. Wrapper shell syntax and prepare-only generation passed for both profiles.

NFS inputs and full logs: project grouper-main-cts-trials-20261216. Source archive, common checkpoint path, per-job effective configs, raw exits and SS8 exits are preserved there. Jobs s8/baseline ran on gaming PC; s4 ran on Proxmox. `main_trial.sh` / `baseline_trial.sh` reproduce the resumed full-flow measurements; the public wrapper runs the normal fresh synthesis/tie-off/PNR flow.
