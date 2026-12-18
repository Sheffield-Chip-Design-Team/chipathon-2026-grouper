---
title: "interconnect_ss: peripheral fabric"
---

`hw/rtl/interconnect_ss.sv` connects `cpu_ss`'s peripheral port to the peripherals: one manager, a decoder, and a
registered response mux. It sits inside `periph_ss`, which also instantiates the peripherals.
[Specification](spec.md) · [Verification plan](verification.md)

## Structure

```{mermaid}
flowchart LR
  M([cpu_ss peripheral port]) --> DEC{decode HADDR}
  DEC -- "0x8000_3xxx" --> U[ahb_uart]
  DEC -- "0x8000_4xxx" --> G[io_ss / ahb_gpio_ctrl]
  DEC -- "0x8000_5xxx" --> Q[ahb_qspi]
  DEC -- "0x8000_6xxx" --> S[ahb_spi_m]
  DEC -- "0x8001_xxxx" --> E[external window<br/>tied off in grouper_soc_top]
  DEC -- other --> D[default subordinate:<br/>two-cycle ERROR]
  U & G & Q & S & E & D --> MUX[response mux<br/>selected on HREADY]
  MUX --> M
```

Every peripheral sees the manager's address phase, write data and the bus `HREADY` unchanged. Only its `HSEL`
differs. The decode result is registered when `HREADY` is high, so the response mux follows the transfer in its data
phase, not the address on the bus. The external window's port leaves `digital_ss` as `ext_ahb_m_if_*`. In this build
`grouper_soc_top` ties it off: `HREADY` 1, `HRESP` 0, `HRDATA` 0.

| Slot | Window | Build |
| --- | --- | --- |
| UART | `0x8000_3000`–`0x8000_3fff` | all |
| GPIO (`io_ss`) | `0x8000_4000`–`0x8000_4fff` | all |
| QSPI | `0x8000_5000`–`0x8000_5fff` | not `GROUPER_LITE` |
| SPI master | `0x8000_6000`–`0x8000_6fff` | all |
| SPI slave (`ahb_spi_s_regs`) | `0x8000_7000`–`0x8000_7fff` | all |
| external | `0x8001_0000`–`0x8001_ffff` | not `GROUPER_LITE` |
| debug (`ahb_debug`) | `0xf000_2000`–`0xf000_2fff` | `DEBUG_PERIPH` only (testbench builds) |

The taped-out Hazard3 build (`config_ace_hz.yaml`) defines neither `GROUPER_LITE` nor `DEBUG_PERIPH`.

## Wait states and errors

A peripheral stalls a transfer by driving `HREADYOUT` low in its data phase, and that reaches the manager as
`HREADY`. An address that no slot decodes is answered by the default subordinate with the two-cycle ERROR that
AHB-Lite requires (issue #32). In the first cycle `HREADY` is low and `HRESP` high; in the second both are high.
`HRDATA` reads `0xBAADBEEF` whenever no slot owns the data phase.

![A GPIO read, then an unmapped address answered with ERROR](../../assets/waves/ahb_error.svg)

Hazard3 turns the ERROR into a load or store access fault. For the SPI master's wait states, see
[its word store](../spi_m/index.md#word-stores).
