# GrouperSoC

A small RISC-V microcontroller on GF180MCU, built by the Sheffield Chip Design Team for the 2026 Chipathon: an RV32EMC `picorv32`, 4 KiB of SRAM, a UART bootloader ROM and a set of serial and GPIO peripherals on AHB-Lite.

These pages describe the RTL on the `dev` branch as of December 2026. Where they disagree with the older planning documents in `docs/hardware/`, check the RTL. Open problems are listed in [Known issues and inconsistencies](spec/10-known-issues.md).

## Where to go

| If you want to | Read |
|---|---|
| Run a simulation | [Getting started](guide/getting-started.md) |
| Harden the chip | [The flow](guide/flow.md) |
| Know what is on the chip | [Overview](spec/01-overview.md) |
| Connect to it | [Integration](spec/02-integration.md) |
| Write firmware | [Memory map](spec/03-memory-map.md), [Boot and software](spec/05-boot-and-software.md), [Peripherals](spec/06-peripherals.md) |
| Find bugs before they find you | [Known issues](spec/10-known-issues.md) |
