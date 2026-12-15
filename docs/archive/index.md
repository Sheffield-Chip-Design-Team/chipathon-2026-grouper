---
title: "Archive"
---

::: {.callout-note}
Nothing in this section describes the Hazard3 build on `hz/ace-8k`. These pages are kept so that requirement IDs and
design history still resolve.
:::

| Page | What it was |
| --- | --- |
| [picorv32 system specification](picorv32-system/01-overview.md) | The `docs/system-spec` pages for the picorv32 `dev` build: PCPI bank switch, 4 KiB RAM, 16 GPIO |
| [SPI slave specification](spi_s/spec.md) and [plan](spi_s/verification.md) | `hw/rtl/spi_s/`. Its sources and block bench remain, but it is not in the Hazard3 SoC |
| [Debug unit specification](debug_unit/spec.md) and [plan](debug_unit/verification.md) | The picorv32 debug unit, replaced by the RISC-V debug module and JTAG DTM |
| [Schematic review](schematic-review.md) | The original architecture review, the source of the first requirement set |
| [Area-reduction verification](area-reduction-verification.md) | Checks for the picorv32 area-reduction work |
