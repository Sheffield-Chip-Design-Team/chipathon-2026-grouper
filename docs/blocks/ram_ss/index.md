---
title: "ram_ss: 8 KiB SRAM"
---

`hw/rtl/ram_ss.sv` builds the 8 KiB RAM from eight `gf180mcu_ocd_ip_sram__sram1024x8m8wm1` macros, each 1024 words
of 8 bits. [Specification](spec.md) · [Verification plan](verification.md)

## Organisation

```{mermaid}
flowchart LR
  A["ram_addr[10:0]"] --> D{"ram_addr[10]"}
  D -- 0 --> B0["bank 0: macros 0–3<br/>byte lanes 0–3"]
  D -- 1 --> B1["bank 1: macros 4–7<br/>byte lanes 0–3"]
  B0 --> MX{bank of last read}
  B1 --> MX
  MX --> R["ram_rdata[31:0]"]
```

`ram_addr` is a word address. Bit 10 selects one of two banks of four macros, one macro per byte lane, and bits 9:0
go to every macro. Only the selected bank is enabled (`CEN` low), so a word access touches four macros. A write
enables only the byte lanes in `ram_wstrb` through the macros' per-bit write enables. The read data comes from the
bank of the most recent read, remembered in `bank_rd`, so `ram_rdata` stays valid until the next read.

| Signal | Macro pin | Meaning |
| --- | --- | --- |
| `ram_read || ram_write` and bank match | `CEN` (active low) | access this cycle |
| `ram_write` | `GWEN` (active low) | write |
| `ram_wstrb[k % 4]` | `WEN[7:0]` (active low) | write this byte lane |
| `ram_addr[9:0]` | `A` | word in the macro |

## One port

Each macro has one address port, so the RAM can do a read or a write in a cycle, not both. `cpu_ss` writes in the
data phase and reads in the address phase, so a read straight after a write would collide. `cpu_ss` replays such a
read one cycle later, at the cost of one wait state:

![A RAM read straight after a RAM write waits one cycle](../../assets/waves/ram_collision.svg)

## Simulation and gate level

RTL simulation uses the macro's behavioural model. The SoC testbenches can preload a program straight into the macro
arrays and skip the UART load. Gate-level simulation needs the same model, because synthesis treats the macro as a
black box. The model checks its own timing and requires `CEN` high before its first falling clock edge.
