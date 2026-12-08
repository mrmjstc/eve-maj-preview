# CPU benchmark data

The raw results behind the [Performance](../../README.md#performance) table. [cpu.csv](cpu.csv) has one row per tool, setting, run and phase.

Each tool ran in a virtual machine with 20 simulated EVE clients, on fresh settings, 3 times. Each run had three 60-second phases:

- `quiet`: nothing happening
- `traffic`: chat and combat log lines being written
- `switching`: a different client brought to the front every second

| Column | Meaning |
|---|---|
| `config` | Short name for the tool and setting |
| `tool` | Tool name and version |
| `setting` | Whether log reading was on |
| `round` | Run number, 1 to 3 |
| `phase` | `quiet`, `traffic` or `switching` |
| `cpu_ms_per_s` | CPU time used per second, summed over the tool's whole process tree (1000 = one full core) |
| `dwm_ms_per_s` | CPU time per second used by Windows' compositor (`dwm.exe`) during the same phase |
| `private_mb` | The tool's private memory, in MB |
| `threads` | The tool's thread count |
| `switches_landed` | In the `switching` phase, how many of the 59 client switches the tool actually made |

The README's table shows the median of the 3 runs for each phase, for the `Logs on` rows and Nicotine (`nicotine_min`), which doesn't read logs.
