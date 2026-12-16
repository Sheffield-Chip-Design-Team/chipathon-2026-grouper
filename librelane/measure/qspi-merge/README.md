# QSPI merge: area before and after

Yosys synthesis of the QSPI block and the interconnect, comparing the
`hz/ace-8k` RTL ("old", one-byte manual mode) with `work/qspi-merge` at 076671d
("new": 32-bit DATA, memory aperture, streaming, sub-word mapped accesses).

- **Job:** eda-hqe 10413, 2026-12-15. The raw output is in [`job-10413.log`](job-10413.log).
- **Script:** [`size_job.sh`](size_job.sh). It is run with `old/` and `new/`
  copies of `qspi.sv`, `ahb_qspi.sv` and `interconnect_ss.sv` staged under
  `/foss/designs`.
- **Flow:** `synth -flatten`, `dfflibmap` + `abc` to
  `gf180mcu_fd_sc_mcu7t5v0__tt_025C_5v00`, then `stat -liberty`.
- **Staged files:** checked byte-for-byte against `origin/hz/ace-8k` and
  `work/qspi-merge` HEAD.

| Top | Old area (µm²) | New area (µm²) | Old GE | New GE | Old flops | New flops | Ratio |
|---|---:|---:|---:|---:|---:|---:|---:|
| `ahb_qspi` (+ `qspi`) | 30,129.1 | 66,738.5 | 2,745 | 6,080 | 207 | 422 | 2.22× |
| `interconnect_ss` | 4,963.3 | 5,297.0 | 452 | 483 | 7 | 7 | 1.07× |

GE uses 1 GE = 10.976 µm² (`nand2_1`); see [`../README.md`](../README.md).
Sequential cells are 47.2% of the new `ahb_qspi` area.

The merge therefore adds about 36,900 µm² (≈3,370 GE) in total. Most of that
is the QSPI block, whose flop count roughly doubles. These are plain
Yosys/ABC numbers with no `SYNTH_STRATEGY`. Do not compare them directly with
the LibreLane `measure-ge` numbers in `../README.md`, which come from a
different flow.
