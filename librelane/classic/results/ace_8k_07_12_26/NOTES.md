# `results/ace_8k_07_12_26/` — job 9677 (full build, 8 KiB RAM, ACE slot, 10 MHz)

picorv32 SoC from `dev` (4360343) hardened into the chipathon ACE slot with
`config_ace.yaml` via `pnr_ace.sh`. Nothing else differs from dev:

- `RAM_8K` (`digital_ss.sv`): `RAM_ADDR_WIDTH = 11`, so `ram_ss.sv` builds two
  banks of four `sram1024x8` macros (8 total) with a registered read-bank mux.
  Firmware still links for 4 KiB.
- `GF180_ICG` (`clk_gate.sv`): the reset controller's clock gate is the PDK
  `icgtp_4` so CTS builds a tree on it. Behaviour is unchanged.
- Floorplan: 1620 x 1620 die, pins from the organisers' ACE DEF template
  (`hw/pd/integration/A12/project_defs/ACE/`), macros in two rows of four,
  Metal4/Metal5 core ring. `scripts/build_ace_pdn_bridges.py` adds the
  Metal2->Metal4 via stacks from the template's power fingers to the ring
  after streamout (`grouper_soc_chip_core.bridged.gds`).

## Result

| check | result |
|---|---|
| route DRC / Magic DRC / LVS | 0 / 0 / 0 |
| setup WNS (ss 125C 3v00) | +25.5 ns at 100 ns |
| hold WNS | **-0.54 ns ss, -0.30 tt, -0.24 ff** (9 / 18 / 23 paths) |
| antenna | 15 nets |
| utilisation | 81 % |

**Not clean:** LibreLane stopped at the hold check. It needs a hold-repair
pass (and the antenna nets) before it is a candidate.

Images: `ace_floorplan.png` (floorplan), `routed.png`, `routed_sram.png`,
`routed_sram_small.jpg`.
