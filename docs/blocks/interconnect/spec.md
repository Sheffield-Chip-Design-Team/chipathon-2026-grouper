---
title: "interconnect_ss specification"
---

Block requirements for `hw/rtl/interconnect_ss.sv`. See [how it works](index.md).

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-IC-001}`GRPR-IC-001` | The fabric shall decode the windows in [the slot table](index.md#structure) for the build's defines, asserting at most one `HSEL`. | [`V-IC-CHK-001`](verification.md#V-IC-CHK-001) |
| []{#GRPR-IC-002}`GRPR-IC-002` | Every slot shall receive the manager's `HADDR`, `HTRANS`, `HWRITE`, `HSIZE`, `HBURST`, `HPROT`, `HMASTLOCK` and `HWDATA` unchanged, and the bus `HREADY` as `HREADYIN`. | [`V-IC-CHK-002`](verification.md#V-IC-CHK-002) |
| []{#GRPR-IC-003}`GRPR-IC-003` | The slot selected in a transfer's address phase shall be registered on `HREADY`, and its `HREADYOUT`, `HRESP` and `HRDATA` shall drive the manager's `HREADY`, `HRESP` and `HRDATA` throughout that transfer's data phase. | [`V-IC-CHK-003`](verification.md#V-IC-CHK-003), [`V-IC-CHK-005`](verification.md#V-IC-CHK-005) |
| []{#GRPR-IC-004}`GRPR-IC-004` | A NONSEQ or SEQ transfer to an undecoded address shall receive the two-cycle ERROR response: `HREADY` low with `HRESP` high, then both high. IDLE and BUSY to any address shall receive a zero-wait OKAY. | [`V-IC-CHK-004`](verification.md#V-IC-CHK-004), [`V-IC-CHK-005`](verification.md#V-IC-CHK-005), [`V-IC-CHK-006`](verification.md#V-IC-CHK-006) |
| []{#GRPR-IC-005}`GRPR-IC-005` | With no slot owning the data phase, `HRDATA` shall read `0xBAADBEEF`. | [`V-IC-CHK-006`](verification.md#V-IC-CHK-006) |
