---
title: "System overview"
---

GrouperSoC is a small RISC-V microcontroller: a Hazard3 core, 1 KiB of boot ROM, 8 KiB of SRAM, a UART, 20 GPIO pads
with alternate functions, an SPI master and a QSPI controller. Everything runs from one 10 MHz clock. A JTAG port gives
full RISC-V debug.

```{mermaid}
flowchart LR
  subgraph chip[GrouperSoC, ACE slot]
    CPU[Hazard3 CPU<br/>RV32EMC]
    DBG[RISC-V debug<br/>module + DTM]
    ROM[(boot ROM<br/>1 KiB)]
    RAM[(SRAM<br/>8 KiB)]
    BUS{{AHB-Lite<br/>fabric}}
    UART[UART]
    GPIO[GPIO + pad mux]
    SPIM[SPI master]
    QSPI[QSPI]
    SPIS[SPI slave]
    CRG[clock and<br/>reset control]
    DBG --- CPU
    CPU --- ROM
    CPU --- RAM
    CPU --- BUS
    BUS --- UART & GPIO & SPIM & QSPI & SPIS
    SPIM --> GPIO
    QSPI --> GPIO
    SPIS --> GPIO
    UART & GPIO & SPIM & QSPI & SPIS -. IRQ .-> CPU
  end
  HOST([host PC]) <-- "uart_tx / uart_rx" --> UART
  JTAGP([debugger]) <-- JTAG --> DBG
  GPIO <--> PADS([gpio_0 … gpio_19])
  PADS <--> MEM([PSRAM / NOR flash<br/>on pads 4–14])
  CLK([clk, rst_n]) --> CRG
```

## A boot, end to end

1. **Reset.** `rst_n` goes low; the [reset controller](../blocks/reset_clock/index.md) holds everything in reset and
   sequences the release with the clock stopped.
2. **Boot ROM.** Hazard3 starts at `0x0000_0000`, the [boot ROM](../blocks/rom_ss/index.md). The bootloader sets up
   the [UART](../blocks/uart/index.md) and prints `hi`.
3. **Load.** The host sends `W` *addr* *len* *words*. The bootloader stores the words to the
   [RAM](../blocks/ram_ss/index.md) at `0x4000_0000`. `R` reads them back for checking.
4. **Bank switch.** The host sends `B`. The bootloader stores 1 to `0x7fff_fffc`. [cpu_ss](../blocks/cpu_ss/index.md)
   swaps ROM and RAM in the map and resets the CPU once the bus is idle.
5. **Run.** The CPU starts again at `0x0000_0000`, now the RAM, and runs the loaded program. The program uses the
   peripherals through the [fabric](../blocks/interconnect/index.md) at `0x8000_xxxx`. It selects the SPI master or
   QSPI pads through [GPIO](../blocks/gpio/index.md) to reach external memory.

A debugger can instead halt the CPU over JTAG at any point, load RAM with system bus access and resume it.

## Where to read next

| To understand | Read |
| --- | --- |
| addresses, boot, reset, interrupts, pads as requirements | [SoC specification](spec.md) |
| how the blocks are wired | [SoC top level](../blocks/soc/index.md) |
| one block in depth | its page under Blocks: how it works, specification, verification plan |
| what is verified and how | [Verification](../verification/index.md) and the [traceability matrix](../verification/traceability.md) |
| what is still open | [Known issues](known-issues.md) |
