# Raw rows

All runs are on one MSI RTX Spark N1X: Windows 11 Pro build 28000, NVIDIA driver 621.47 (CUDA 13.5), 96 GB assigned to
the GPU, 65,536-token context, prompt cache off. Measured 2026-12-04.

Each file is one run with one JSON object per line. `bench-*` files come from [`scripts/bench.py`](../scripts/bench.py),
`greedy-*` files from [`scripts/greedy-check.py`](../scripts/greedy-check.py).

## `msi-max/`: the README table

MSI performance setting at its maximum, with nothing else running.

| File | What |
|---|---|
| `bench-dflash2-1` | Right after switching the MSI setting. The binary came from an earlier checkout of the same source tree. |
| `bench-dflash2-2`, `bench-mtp`, `bench-plain` | This repository's build, on an idle machine. |

## `balanced/`

Windows power plan "Balanced", MSI performance setting at its default. The binary came from an earlier checkout of the
same source tree.

| File | What |
|---|---|
| `bench-dflash2-1` | The first run, right after the 44 GiB download. Each prompt's first prefill pass was slow (2.0–2.2k tok/s). |
| `greedy-dflash2`, `greedy-plain`, `greedy-mtp` | The token hashes per mode, solo and concurrent. |
| `bench-plain`, `bench-mtp`, `bench-dflash2-2`, `-3` | The remaining runs. |

## `msi-max-busy/`

MSI setting at maximum, but measured right after this repository's 12-minute build.

| File | What |
|---|---|
| `greedy-*`, `bench-dflash2-1`, `-2`, `bench-mtp`, `bench-plain` | The runs straight after the build. |
| `bench-dflash2-cooled` | The run after 10 minutes idle, with the GPU at 42 °C. |

These runs were 10–17% slower in prefill and up to 10% slower in decode than `msi-max/`. The old and new binaries gave
the same speed side by side in that state. The GPU's power and thermal throttle counters did not move, and the battery
was neither charging nor discharging. The likely cause is Windows still scanning and indexing the thousands of files
the build had written: Defender logged cloud lookups for new files at the time. Twenty minutes later, on an idle
machine, the same binary gave the `msi-max/` figures.

The token hashes in `greedy-*` do not depend on speed: all seven prompts gave one hash each across the three modes,
solo and concurrent.

## `tool-eval-bench/`

tool-eval-bench 3.2.0's own reports for its hard-mode suite at temperatures 0.0, 0.5 and 1.0, as written by the tool.
Only the host-name line was replaced. The settings are in each report's header and in the main README.
