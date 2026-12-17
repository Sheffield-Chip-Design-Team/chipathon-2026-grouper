# Archived: picorv32 Debug Unit acceptance test

Moved here on 17 Dec 2026. These exercised the picorv32-era Debug Unit over the
SPI slave (`DBG_ENABLE`, `BUS_LOCK`, `BUS_WRITE`, `BUS_UNLOCK`). Neither block
is in the Hazard3 SoC, whose debug path is the JTAG DTM (`test_hazard3.py`).

- `test_debug_heartbeat.c`: was `sw/tests/`; firmware incrementing a RAM word.
- `test_debug.py`: was `hw/tb/top/`; the cocotb suite of the `debug_unit`
  target of `grouper_soc_directed`, with the `build_fw_heartbeat` hook.

To revive them, restore all three from the commit before the move.
