---
title: "chip_core specification"
---

Block requirements for `hw/pd/grouper_soc_chip_core.sv`. The SoC-level pad requirements are
[`GRPR-SOC-015`](../../system/spec.md#GRPR-SOC-015), [`GRPR-SOC-038`](../../system/spec.md#GRPR-SOC-038) and [`GRPR-SOC-039`](../../system/spec.md#GRPR-SOC-039) in the [SoC specification](../../system/spec.md).

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-CHIP-001}`GRPR-CHIP-001` | Every pad control line named by the integration DEF shall be a single-bit port of `grouper_soc_chip_core`: `_IN`, `_OUT`, `_OE`, `_CS`, `_SL`, `_IE`, `_PU`, `_PD`, `_PDRV0`, `_PDRV1` for bidirectional pads and `_PU`/`_PD` for input pads. | [`V-CHIP-CHK-001`](verification.md#V-CHIP-CHK-001) |
| []{#GRPR-CHIP-002}`GRPR-CHIP-002` | Pad `gpio_N` shall connect to bit *N* of every `grouper_soc_top` GPIO vector, for N = 0..19. | [`V-CHIP-CHK-002`](verification.md#V-CHIP-CHK-002) |
| []{#GRPR-CHIP-003}`GRPR-CHIP-003` | The fixed controls shall be the constants in [the pad list](index.md#pad-list). | [`V-CHIP-CHK-003`](verification.md#V-CHIP-CHK-003) |
