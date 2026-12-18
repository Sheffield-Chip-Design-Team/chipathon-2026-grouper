# Issue drafts, 17 Dec 2026 (posted and closed as #60-#73)

One file per issue: title, labels, body, then the closing comment. `fe67ecb` is filled in after the local commit; nothing refers to an unpushed commit once posted.

- [ahb_spi_m: MOSI changes on a sampling edge at CLKDIV 0; mode 0 sets each bit up only one HCLK early](spim-034.md) #60 [bug]
- [ahb_spi_m: in mode 3 the last bit's sampling edge coincides with CS_N rising](spim-035.md) #61 [bug]
- [ahb_spi_m: CPHA=1 is wrong on the wire (mode 3 slaves read every byte one bit early); the testbench monitor shared the mistake](spim-036.md) #62 [bug]
- [ahb_spi_m: CS_N setup to the first SCK edge was not a half period (SPIM-ISSUE-025 not fully met)](spim-025.md) #63 [bug]
- [ahb_spi_m: a data phase entered before its first byte arrived sent 0x00 and shifted every byte one place late](spim-037.md) #64 [bug]
- [ahb_spi_m: an address-first transfer sent 0x00 as its first address byte](spim-038.md) #65 [bug]
- [ahb_spi_m: UNDERRUN is set by every write of three or more bytes, even with the TX FIFO full](spim-039.md) #66 [bug]
- [ahb_spi_m: a CMD or CTRL store in the cycle after START rewrites the transfer that is starting; BUSY reads 0 in that cycle](spim-040.md) #67 [bug]
- [ahb_spi_m: a read consumes a TX byte queued for a later write, and that write then hangs](spim-041.md) #68 [bug]
- [Verification: RTL simulation booted a rebuilt boot ROM, not the image in the layout](ver-rom.md) #69 [bug]
- [Verification: io_ss block test covered 44% of lines; pad-control registers untested through io_ss](ver-ioss.md) #70 [enhancement]
- [Verification: four QSPI legs built without coverage, so no coverage floor could guard them](ver-qspicov.md) #71 [enhancement]
- [Formal: deeper bounded runs for cpu_ss and the QSPI liveness/data properties](ver-formaldeep.md) #72 [enhancement]
- [Clean-up: archive the picorv32 debug-unit acceptance test (debug_unit target, test_debug.py, test_debug_heartbeat.c)](ver-dbgunit.md) #73 [enhancement]
