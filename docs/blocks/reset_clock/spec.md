---
title: "Clocks and resets specification"
---

Block requirements for `hw/rtl/common/reset_controller.sv`, `clk_gate.sv`, the reset root buffer and the GPIO
synchronisers in `hw/rtl/grouper_soc_top.sv`. See [how it works](index.md).

| ID | Requirement | Verified by |
| --- | --- | --- |
| []{#GRPR-CRG-001}`GRPR-CRG-001` | `reset_controller` shall assert `rst_n_o` low and stop `clk_o` asynchronously when `rst_n_i` goes low. | [`V-CRG-CHK-001`](verification.md#V-CRG-CHK-001) |
| []{#GRPR-CRG-002}`GRPR-CRG-002` | After `rst_n_i` rises (through a 2-flop synchroniser), the controller shall step, 2^`CTR_WIDTH` clocks apart: reset with clock off; reset with clock on; reset with clock off; reset released with clock off; run (clock on). | [`V-CRG-CHK-001`](verification.md#V-CRG-CHK-001), [`V-CRG-CHK-002`](verification.md#V-CRG-CHK-002) |
| []{#GRPR-CRG-003}`GRPR-CRG-003` | `clk_gate` shall be glitch-free: the PDK integrated clock gate `icgtp_4` under `GF180_ICG`, otherwise a latch that is transparent while the clock is low, ANDed with the clock. | [`V-CRG-CHK-003`](verification.md#V-CRG-CHK-003) |
| []{#GRPR-CRG-004}`GRPR-CRG-004` | The SoC reset shall be distributed from the output of the instance `u_glbl_rst_buf.u_rst_buf.u_buf` (a `buf_16`), which the SDC names for its reset multicycle exception. | [`V-CRG-CHK-004`](verification.md#V-CRG-CHK-004) |
| []{#GRPR-CRG-005}`GRPR-CRG-005` | Each GPIO input shall pass through a 2-flop synchroniser clocked by `clk_soc` and reset by `rst_n_soc`; `gpio_sync_en_n[i]` = 1 shall bypass it for pad *i*. | [`V-CRG-CHK-005`](verification.md#V-CRG-CHK-005) |
