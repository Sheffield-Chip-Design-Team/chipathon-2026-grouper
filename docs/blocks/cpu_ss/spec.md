---
title: "cpu_ss specification"
---

Block requirements for `hw/rtl/cpu_ss.sv`. The SoC-level behaviour they implement is in the
[SoC specification](../../system/spec.md); [how it works](index.md) explains the design.

## Configuration

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-CPUSS-001}`GRPR-CPUSS-001` | `cpu_ss` shall instantiate `hazard3_cpu_1port` as RV32EMC (`EXTENSION_E`, `_M`, `_C`; no `_A`), with `CSR_COUNTER`, `EXTENSION_XH3IRQ` and `NUM_IRQS` = 7, `DEBUG_SUPPORT` and 2 breakpoint triggers, reset vector `0x0000_0000`. | [`V-CPUSS-CHK-001`](verification.md#V-CPUSS-CHK-001) |
| []{#GRPR-CPUSS-002}`GRPR-CPUSS-002` | Firmware shall be built `-march=rv32emc -mabi=ilp32e`. An instruction that names `x16`–`x31` shall trap as illegal. | [`V-CPUSS-CHK-002`](verification.md#V-CPUSS-CHK-002) |

## Decode and memories

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-CPUSS-003}`GRPR-CPUSS-003` | `cpu_ss` shall decode Hazard3's transfers by `HADDR[31:29]`: `1xx` to the peripheral port, `011` to the bank-switch register, otherwise to the ROM when `HADDR[30]` equals the bank-switch register and to the RAM when it does not. | [`V-CPUSS-CHK-003`](verification.md#V-CPUSS-CHK-003) |
| []{#GRPR-CPUSS-004}`GRPR-CPUSS-004` | A ROM read shall drive `rom_read` and `rom_addr = HADDR[9:2]` in its address phase and return `rom_rdata` in its data phase with no wait state. A ROM write shall complete OKAY and have no effect. | [`V-CPUSS-CHK-004`](verification.md#V-CPUSS-CHK-004) |
| []{#GRPR-CPUSS-005}`GRPR-CPUSS-005` | A RAM write shall drive `ram_write`, `ram_addr` from the registered address, `ram_wdata = HWDATA` and byte strobes from `HSIZE`/`HADDR[1:0]` in its data phase. A RAM read shall drive `ram_read` in its address phase and return `ram_rdata` in its data phase. | [`V-CPUSS-CHK-005`](verification.md#V-CPUSS-CHK-005) |
| []{#GRPR-CPUSS-006}`GRPR-CPUSS-006` | A RAM read whose address phase coincides with a RAM write's data phase shall be replayed from its registered address in the next cycle, with `HREADY` held low to the CPU for that one cycle, and shall return the newly written data if the addresses match. | [`V-CPUSS-CHK-006`](verification.md#V-CPUSS-CHK-006) |
| []{#GRPR-CPUSS-007}`GRPR-CPUSS-007` | Accesses to the ROM, RAM and bank-switch register shall always complete OKAY. Only the peripheral port can return ERROR, and its `HRESP` shall reach the CPU unchanged. | [`V-CPUSS-CHK-004`](verification.md#V-CPUSS-CHK-004), [`V-CPUSS-CHK-007`](verification.md#V-CPUSS-CHK-007) |

## Peripheral port

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-CPUSS-008}`GRPR-CPUSS-008` | The peripheral port shall be an AHB-Lite manager. It forwards `HADDR`, `HSIZE`, `HWRITE`, `HBURST`, `HPROT`, `HMASTLOCK` and `HWDATA` from Hazard3, and `HTRANS` only for peripheral addresses. `HTRANS` shall be IDLE while a RAM read is replayed or a CPU reset is waiting for the bus. | [`V-CPUSS-CHK-008`](verification.md#V-CPUSS-CHK-008) |

## Bank switch and CPU reset

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-CPUSS-009}`GRPR-CPUSS-009` | A write to exactly `0x7fff_fffc` shall load bit 0 of `HWDATA` into the bank-switch register in its data phase and set a pending CPU reset request. Reads in `0x6000_0000`–`0x7fff_ffff` return the register in bit 0, zero elsewhere. The register is reset only by `HRESETn`. | [`V-CPUSS-CHK-009`](verification.md#V-CPUSS-CHK-009) |
| []{#GRPR-CPUSS-010}`GRPR-CPUSS-010` | A CPU reset request (`ndmreset`, hart reset, or a pending bank-switch request, counting from the bank-switch store's own data phase) shall, at the next completing data phase, set `block_r`. While `block_r` is set no address phase is taken: peripheral `HTRANS` is held IDLE and nothing goes to the ROM, RAM or bank register. `block_r` shall not hold the CPU's `HREADY` low. | [`V-CPUSS-CHK-010`](verification.md#V-CPUSS-CHK-010), [`V-CPUSS-CHK-011`](verification.md#V-CPUSS-CHK-011), [`V-CPUSS-COV-001`](verification.md#V-CPUSS-COV-001) |
| []{#GRPR-CPUSS-011}`GRPR-CPUSS-011` | While `block_r` is set, a data phase already in progress shall run to completion on its port with the CPU's write data. `rst_go_r` shall assert on the edge where that data phase completes with `block_r` set, and it resets the CPU through `hazard3_reset_sync`. The address phase the CPU presents in that cycle is swallowed: it gets no data phase. Once `block_r` is set the reset shall follow, even if the request goes away. The bank-switch request clears when `rst_go_r` asserts. | [`V-CPUSS-CHK-010`](verification.md#V-CPUSS-CHK-010), [`V-CPUSS-CHK-011`](verification.md#V-CPUSS-CHK-011) |
| []{#GRPR-CPUSS-012}`GRPR-CPUSS-012` | A CPU reset shall not reset the debug module, the DTM, the bank-switch register, the peripheral bus or any peripheral. The debug module sees reset done through `rst_n_cpu`. | [`V-CPUSS-CHK-012`](verification.md#V-CPUSS-CHK-012), [`V-CPUSS-CHK-014`](verification.md#V-CPUSS-CHK-014) |

## Debug and interrupts

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-CPUSS-013}`GRPR-CPUSS-013` | `hazard3_jtag_dtm` shall present IDCODE `0x0000_0067`, be reset by `HRESETn` as `trst_n`, and cross DMI accesses into `HCLK`. `dmihardreset` resets only the DMI side. | [`V-CPUSS-CHK-013`](verification.md#V-CPUSS-CHK-013), [`V-CPUSS-CHK-014`](verification.md#V-CPUSS-CHK-014), [`V-CPUSS-CHK-015`](verification.md#V-CPUSS-CHK-015) |
| []{#GRPR-CPUSS-014}`GRPR-CPUSS-014` | `hazard3_dm` shall support one hart and system bus access (`HAVE_SBA`). Its SBA port shares the CPU's bus through `hazard3_cpu_1port`. | [`V-CPUSS-CHK-013`](verification.md#V-CPUSS-CHK-013) |
| []{#GRPR-CPUSS-015}`GRPR-CPUSS-015` | `irq[6:0]` shall be level-sensitive external interrupt inputs, individually enabled through `meiea`, all disabled at reset. Of the enabled sources waiting, the lowest number shall be served first. | [`V-CPUSS-CHK-016`](verification.md#V-CPUSS-CHK-016), [`V-CPUSS-CHK-017`](verification.md#V-CPUSS-CHK-017) |
