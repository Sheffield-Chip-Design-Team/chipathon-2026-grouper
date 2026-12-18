---
title: "SoC top level"
---

How the blocks are put together: `grouper_soc_top` → `digital_ss` → `cpu_ss` and `periph_ss`. Each block's own page
explains its internals; this page shows the wiring between them. The requirements are in the
[SoC specification](../../system/spec.md).

## Hierarchy

```
grouper_soc_chip_core            hw/pd/   pad-facing ports, fixed pad controls        → chip_core
└─ grouper_soc_top               hw/rtl/  clocks, resets, GPIO input synchronisers    → reset_clock
   ├─ reset_controller                    reset sequencing + clk_gate
   ├─ u_glbl_rst_buf                      reset root buffer (named by the SDC)
   ├─ gen_gpio_sync[0..19]                2-flop synchronisers, bypassable
   └─ u_grouper_soc_dig_ss  digital_ss
      ├─ u_cpu_ss       cpu_ss            Hazard3, DM, DTM, decode, bank switch        → cpu_ss
      ├─ u_rom_ss       rom_ss            boot ROM                                    → rom_ss
      ├─ u_ram_ss       ram_ss            8 KiB, 8 macros                             → ram_ss
      └─ u_periph_ss    periph_ss
         ├─ interconnect_ss               decode + response mux                       → interconnect
         ├─ ahb_uart                      UART, IRQ sources                           → uart
         ├─ io_ss                         ahb_gpio_ctrl + pad mux                     → gpio
         ├─ ahb_qspi                      QSPI (pads via io_ss)                       → qspi
         ├─ ahb_spi_m                     SPI master (pads via io_ss)                 → spi_m
         └─ ahb_spi_s_regs                SPI slave (pads via io_ss)                  → spi_s
```

## Connections

```{mermaid}
flowchart TB
  subgraph top[grouper_soc_top]
    RC[reset_controller] -->|clk_soc, rst_n_soc| DSS
    SYNC[GPIO synchronisers x20]
    subgraph DSS[digital_ss]
      subgraph CPU[cpu_ss]
        HZ[Hazard3] --- DM[debug module] --- DTM[JTAG DTM]
      end
      ROM[rom_ss]
      RAM[ram_ss]
      subgraph PSS[periph_ss]
        IC[interconnect_ss]
        UART[ahb_uart]
        IO[io_ss: ahb_gpio_ctrl + mux]
        QSPI[ahb_qspi]
        SPIM[ahb_spi_m]
        SPIS[ahb_spi_s_regs]
      end
    end
  end
  CPU -- rom_addr / rom_read / rom_rdata --> ROM
  CPU -- ram_addr / read / write / wdata / wstrb / rdata --> RAM
  CPU == AHB-Lite manager port ==> IC
  IC == HSEL + shared bus ==> UART & IO & QSPI & SPIM & SPIS
  IC -. ext window, tied off .-> EXT([OKAY, HRDATA 0])
  UART & SPIS & SPIM & QSPI & IO -- "irq[6:0]" --> CPU
  IO -- ss, sck, mosi --> SPIS
  SPIS -- miso + oe, attn --> IO
  SPIM -- sck, mosi, ss / miso --> IO
  QSPI -- sck, ce_n[1:0], sio[3:0] + oe --> IO
  IO -- "gpio_out/oe/ie/pu/pd/cs/sl, sync_en_n" --> PADS([gpio pads 0-19])
  PADS --> SYNC --> IO
  UART -- uart_tx / uart_rx --> UPADS([uart pads])
  DTM -- tck/tms/tdi/tdo --> JPADS([jtag pads])
```

| Interface | Between | Kind |
| --- | --- | --- |
| ROM port | `cpu_ss` → `rom_ss` | synchronous read: address phase in, data next cycle |
| RAM port | `cpu_ss` → `ram_ss` | single port: read in address phase, write in data phase |
| Peripheral bus | `cpu_ss` → `interconnect_ss` → peripherals | AHB-Lite, 32-bit, single manager, flat signal groups (no SystemVerilog interfaces across hierarchy, so the netlist keeps every connection) |
| IRQs | `periph_ss` → `cpu_ss` | 7 level signals, [listed here](../cpu_ss/index.md#interrupts) |
| Serial pads | `ahb_spi_m`, `ahb_spi_s_regs`, `ahb_qspi` → `io_ss` | each peripheral's pins go through the GPIO alternate-function mux |
| External window | `periph_ss` → `digital_ss` ports | `ext_ahb_m_if_*`, tied off in `grouper_soc_top` |
