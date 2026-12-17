# Formal: deeper bounded runs for cpu_ss and the QSPI liveness/data properties

Labels: enhancement

## Body

**Area:** `hw/formal/`. **Found:** formal review, 17 Dec 2026.

### What happened
The `cpu_ss` full proof and the QSPI liveness (`live`) and window data-integrity (`data`) tasks do not close unbounded in reasonable time, and only shallow bounds had been recorded. There was no single command to rerun the deep bounded checks.

## Closing comment

Added in <COMMIT-B>: `make formal-deep` runs `cpu_ss.sby deep` (BMC depth 40), `ahb_qspi.sby live_bmc` (BMC 160) and `ahb_qspi.sby data_bmc` (BMC 80). All three pass: 766 s, 1184 s and 1399 s on an M-series Mac. Recorded in `hw/formal/README.md`.
