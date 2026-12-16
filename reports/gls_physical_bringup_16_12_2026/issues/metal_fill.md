# Metal density: Metal4/Metal5 below 30% over the die (M4.4, M5.4, MT.3)

**Layout:** `ace_hz_hzfix_signoff` (`final/gds`, bridged). Found 2026-12-16;
`reports/gls_physical_bringup_16_12_2026/REPORT.md` section 2.1.

## What

The KLayout full deck on the bridged GDS reports three density rules: M4.4, M5.4 and MT.3 (> 30% over the
die). Our block alone is under 30% on Metal4/Metal5 whatever fill we add.
`hw/pd/checks/metal_coverage.py` measures coverage over the block's bounding box:

| | Metal1 | Metal2 | Metal3 | Metal4 | Metal5 |
|---|---|---|---|---|---|
| no fill | 39.6% | 36.1% | 41.1% | 10.5% | 9.8% |
| PDK `fill_all.rb`, default | 40.1% | 36.4% | 41.4% | 11.0% | 19.4% |
| PDK fill, `Metal4_ignore_active` / `Metal5_ignore_active` | 40.1% | 36.4% | 41.4% | 29.7% | 26.2% |

Default fill keeps 2 µm clear of metal on the layers above and below (DM.4–DM.7). With Metal3 at 41%, that
leaves little room on Metal4/5. The relaxed mode drops that clearance and draws fill as ordinary metal. That
adds coupling to signal routing above and below, which has not been checked (extra capacitance, DRC of the
relaxed fill).

The organisers' integration repo (`chipathon2026` @ `7ef5dcf`, `agent/project-padframe-makefile` @ `5f41f66`)
has no metal-fill step, only pad fillers.

## Decision needed

Confirm with the organisers or wafer.space:

1. Does chip-level metal fill run on the assembled die, and in which mode?
2. If the relaxed mode is used, should we re-run STA with fill parasitics on our block?
3. Should we add our own fill to the block instead?
