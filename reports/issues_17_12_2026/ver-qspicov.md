# Verification: four QSPI legs built without coverage, so no coverage floor could guard them

Labels: enhancement

## Body

**Area:** `hw/tb/qspi/qspi_directed.core`. **Found:** coverage review, 17 Dec 2026.

### What happened
The `stream`, `cross`, `n25q` and `aperture` targets were built without `--coverage`; `.github/coverage-floors.yaml` noted they had no floors.

## Closing comment

Fixed in <COMMIT-B>: `--coverage` on all four, and floors one point under the measured values:

| leg | line | toggle | branch | expr |
|---|---|---|---|---|
| ahb_qspi_stream | 65.0 | 53.4 | 57.3 | 71.0 |
| ahb_qspi_cross | 55.4 | 77.0 | 63.3 | 71.3 |
| ahb_qspi_n25q | 66.3 | 77.5 | 72.5 | 75.2 |
| ahb_qspi_aperture | 75.0 | 26.8 | 91.7 | 68.8 |

(Each leg covers only the part of the block it targets; `ahb_qspi_directed` remains the block-wide figure, 92% line.)
