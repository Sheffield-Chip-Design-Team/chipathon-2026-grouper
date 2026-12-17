# Verification: io_ss block test covered 44% of lines; pad-control registers untested through io_ss

Labels: enhancement

## Body

**Area:** `hw/tb/io_ss/test_io_ss.py`. **Found:** coverage review, 17 Dec 2026.

### What happened
`io_ss_directed` measured line 44.2%, toggle 43.9%, branch 81.2%, expression 70%. The pad mux was tested, but nothing checked the register block as `io_ss` wires it: reset values, the pad-control outputs (pull-up/down, slew, drive, input enable, synchroniser bypass), byte and halfword writes, `RO_MASK`, `GPIO_IN`, or error responses. Swapping the pull-up and pull-down outputs went unnoticed.

## Closing comment

Fixed in <COMMIT-B>. New `test_registers_through_io_ss`: every register resets to 0 and reads back what was written; each pad-control register reaches its pin; byte and halfword writes touch only their lanes (every register × size, twice, shuffled); `RO_MASK` holds `GPIO_OUT` bits; `GPIO_IN` reads the pads; writes to `GPIO_IN` and to reserved offsets ERROR and change nothing; reserved offsets read 0 with OKAY.

Coverage now line 95.3%, toggle 75.9%, branch 100%, expression 95%. A mutant swapping `gpio_pu`/`gpio_pd` in `io_ss.sv` is caught. Floors raised in `.github/coverage-floors.yaml`.
