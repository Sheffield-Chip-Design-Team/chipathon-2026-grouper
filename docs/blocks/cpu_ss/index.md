---
title: "cpu_ss: CPU subsystem"
---

`hw/rtl/cpu_ss.sv` holds the Hazard3 core, its JTAG debug transport and debug module, and the logic that turns Hazard3's
single AHB port into four destinations: the boot ROM, the RAM, the bank-switch register and the peripheral bus. It
also decides when the CPU may be reset.
[Specification](spec.md) · [Verification plan](verification.md)

## Structure

```{mermaid}
flowchart LR
  JTAG([jtag_tck/tms/tdi/tdo]) --> DTM[hazard3_jtag_dtm<br/>IDCODE 0x67]
  DTM -- DMI --> DM[hazard3_dm<br/>halt, resume, abstract cmds, SBA]
  DM -- dbg_* / sbus --> CPU[hazard3_cpu_1port<br/>RV32EMC + Xh3irq]
  IRQ([irq 6:0 from the peripherals]) --> CPU
  CPU -- "AHB (c_h*)" --> DEC{address decode}
  DEC -- "bank ? 0x4… : 0x0…" --> ROM[rom_ss]
  DEC -- "bank ? 0x0… : 0x4…" --> RAM[ram_ss]
  DEC -- "0x6000_0000–0x7fff_ffff" --> BS[(bank_switch)]
  DEC -- "0x8000_0000+" --> AHB([peripheral AHB<br/>to interconnect_ss])
  BS -- bank --> DEC
  RST[reset gate<br/>block_r, rst_go_r] -- rst_n_cpu --> CPU
  DM -- "ndmreset, hartreset" --> RST
  BS -- "bank_write" --> RST
```

The debug module reaches memory in two ways: through the hart, with abstract commands and the program buffer, and
directly, with system bus access. Hazard3's 1-port wrapper arbitrates the SBA port onto the CPU's single bus, so
`cpu_ss` still has one manager behind it.

## Address decode

The top three address bits pick the destination. The ROM and RAM swap places when the bank-switch register is 1:

| `HADDR[31:29]` | Destination |
| --- | --- |
| `1xx` | peripheral AHB port (`HTRANS` forwarded) |
| `011` | bank-switch register |
| `00x`, `010` | ROM if `HADDR[30] == bank_switch`, otherwise RAM |

The ROM index is `HADDR[9:2]` and the RAM index `HADDR[12:2]`; both are partial decodes that alias.

## ROM and RAM timing

The ROM and RAM are synchronous memories driven directly from the address phase, so a read returns its data in the
next cycle with no wait state. A RAM write uses the RAM port in its *data* phase, because that is when `HWDATA` is
valid. A RAM read issued in that same cycle would need the port too, so `cpu_ss` replays it one cycle later and holds
`HREADY` low for that one cycle:

![A RAM read straight after a RAM write waits one cycle](../../assets/waves/ram_collision.svg)

## The bank switch

The boot ROM ends by storing 1 to `0x7fff_fffc`. That store sets `bank_switch` (bit 0 of the data) and requests a
CPU-only reset. When the CPU comes out of reset it fetches from `0x0000_0000` again, which is now the RAM holding the
loaded program. The register survives that reset; only the chip reset clears it.

## Reset waits for the bus

Three sources reset the CPU without resetting anything else: the bank-switch store, the debug module's `ndmreset`, and
a debug hart reset. Peripherals keep running across that reset, so it must not land in the middle of a transfer
(issue #44). The request is therefore held off until the data phase in flight has completed:

1. At the next transfer boundary `block_r` sets. From then on no address phase is taken: the peripheral `HTRANS` is
   forced to IDLE, and nothing is sent to the ROM, the RAM or the bank register.
2. The data phase already in flight runs to completion as normal, and the CPU sees its result.
3. On the edge where it completes, `rst_go_r` asserts into the CPU reset synchroniser. The address phase the CPU
   presented in that cycle looks accepted to the CPU, but it is swallowed: the CPU is in reset before its data phase.

`block_r` never holds the CPU's `HREADY` low. The first version of the fix (`052a550`) did, and formal (job 10389)
showed that breaks AHB-Lite on the CPU port: an IDLE data phase got a wait state, and `HREADY` stayed low while the
CPU was in reset. `62d516d` replaced it with the scheme above, and the formal tasks pass on it (job 10391).

A NONSEQ the CPU has already driven during a wait state must stay until it is accepted (AHB-Lite §3.6.2). So a
request that arrives mid-wait lets that one transfer through and blocks the next.

`sw/tests/test_reset_inflight.c` exercises the hard case: a SPI master word store issued directly after the
bank-switch store, so its address phase sits in the bank-switch store's data phase. Both runs below are from
`hw/tb/top/wave_window.py` (`WAVE_WINDOW=1`), cycle 0 being the bank-switch store's data phase.

**Before the fix** (job 10386). The CPU is reset one cycle later, in the SPI store's data phase. `HWDATA` falls to the
CPU's reset value, and the SPI master pushes four `00` bytes into its FIFO. The PSRAM later receives `00 00 00 00`
instead of `AA BB CC DD`:

![Before: the CPU reset cuts the SPI store's data phase](../../assets/waves/bank_switch_before.svg)

**After the fix** (job 10393, `62d516d`). `block_r` rises with the request. The CPU's next fetch (`0x…dc`) never
reaches the bus, and the SPI store completes with its real data: `AA`, `BB`, `CC`, `DD` are pushed while the SPI
master holds `HREADY` low for three cycles (its own wait states, passed through to the CPU). The data phase ends in
cycle 4, `rst_go_r` and the CPU reset follow in cycle 5, and the CPU fetches from `0x0` again in cycle 11:

![After: the store completes, then the CPU is reset](../../assets/waves/bank_switch_after.svg)

The cost is the rest of the transfer in flight: here the reset lands 4 cycles later than before the fix. The
swallowed fetch is simply lost with the old CPU state; the restarted CPU fetches from `0x0`.

## Interrupts

Seven level inputs to Hazard3's external interrupt controller (Xh3irq):

| `irq` | Source | The source's own enable |
| --- | --- | --- |
| 0 | UART RX data pending | — |
| 1 | UART RX error pending | — |
| 2 | [SPI slave](../spi_s/index.md) event | `IRQ_EN` |
| 3 | SPI master done or error | `CTRL.IE_*` and `IRQ_EN` |
| 4 | QSPI done or error | `CTRL.IE_*` |
| 5 | GPIO edge on pads 16–19 | `GPIO_IRQ_EN` |
| 6 | UART TX FIFO empty (true whenever the UART is idle) | — |

Firmware enables each through `meiea` (`set_irq_mask()`), which resets to 0, so nothing interrupts until it does. To
mask or unmask a few sources and leave the rest, use `irq_mask_bits()` / `irq_unmask_bits()` rather than
`set_irq_mask(irq_mask | x)`: the default handler of a source with none of its own masks that source, and a copy of
`irq_mask` read before it did would undo that. The UART handler checks every `STATUS` read for errors while it drains
the RX FIFO, because reading `STATUS` clears them.
There are no priority levels and no nesting: of the enabled sources waiting, the lowest number is served first. Traps enter
`sw/src/irq_vec_rv32e.S`. There is no timer interrupt. Performance counters come out of reset stopped, and
`start_irq_rv32e.S` clears `mcountinhibit`.

## Debug

| Item | Value |
| --- | --- |
| JTAG IDCODE | `0x0000_0067` |
| IR for DMI | `0x11` |
| Debug spec | RISC-V External Debug 0.13 |
| Features | halt, resume, single step, abstract register access, program buffer, system bus access, 2 breakpoint triggers |
| Resets | `ndmreset` and hart reset both reset the CPU only, through the reset gate above; `dmihardreset` resets the DMI |
| Clocks | the DTM runs on `jtag_tck` and crosses to `HCLK` inside `hazard3_jtag_dtm`; the DM runs on `HCLK` |
