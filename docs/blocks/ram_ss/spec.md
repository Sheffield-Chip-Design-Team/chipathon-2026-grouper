---
title: "ram_ss specification"
---

Block requirements for `hw/rtl/ram_ss.sv`. See [how it works](index.md).

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-RAM-001}`GRPR-RAM-001` | `ram_ss` shall provide 2048 32-bit words (8 KiB) from eight `sram1024x8m8wm1` macros: `ram_addr[10]` selects bank 0 (macros 0–3) or bank 1 (macros 4–7), and macro *k* holds byte lane *k* mod 4. `ADDR_WIDTH` other than 11 shall be an elaboration error. | [`V-RAM-CHK-001`](verification.md#V-RAM-CHK-001), [`V-RAM-CHK-002`](verification.md#V-RAM-CHK-002) |
| []{#GRPR-RAM-002}`GRPR-RAM-002` | The RAM shall be single-ported: one read or one write per cycle. The user shall not assert `ram_read` and `ram_write` together (`cpu_ss` replays a colliding read, [`GRPR-CPUSS-006`](../cpu_ss/spec.md#GRPR-CPUSS-006)). | [`V-RAM-CHK-003`](verification.md#V-RAM-CHK-003) |
| []{#GRPR-RAM-003}`GRPR-RAM-003` | A write shall change only the byte lanes set in `ram_wstrb`, in the addressed bank only. | [`V-RAM-CHK-004`](verification.md#V-RAM-CHK-004) |
| []{#GRPR-RAM-004}`GRPR-RAM-004` | A read shall return the addressed word on `ram_rdata` from the next cycle, from the bank it addressed, and hold it until the next read. | [`V-RAM-CHK-002`](verification.md#V-RAM-CHK-002), [`V-RAM-CHK-005`](verification.md#V-RAM-CHK-005) |
