# Measuring F1NCH on macOS

The meter reads per-process kernel counters once per second. It runs outside the monitored release build. You can compare the archived [results](results) without installing anything. The aggregate CPU value is a fraction of one logical core. Memory is the median physical footprint during the window. The energy counter represents CPU work attributed to this process by [Apple’s XNU Recount subsystem](https://github.com/apple-oss-distributions/xnu/blob/main/doc/observability/recount.md). Display, WindowServer, networking hardware and total system power are outside this measure. A meter reading of zero energy on an unsupported system is unavailable.

## Compare the included measurements

In this directory, run the following commands with Python 3. Each pair of menu bar recordings has a 5-second startup allowance, 175 seconds of measured time and 5 seconds of padding. Each dashboard and post-close recording lasts 62 seconds, with seconds 1 through 61 used for the comparison.

```sh
python3 summary.py results/before.csv results/before2.csv
python3 summary.py results/after.csv results/after2.csv
python3 summary.py results/low-power.csv
python3 summary.py --start 1 --end 61 results/before-dashboard.csv results/after-dashboard.csv
python3 summary.py --start 1 --end 61 results/before-closed.csv results/after-closed.csv
```

The low-power file contains one 5.1 run with the 30-second setting. Compare it with the mean of the two 5.1 runs at ten seconds. To include the first five seconds of a menu bar run, use `--start 0 --end 180`. The meter starts just after process creation, so this longer window still excludes the brief period before its first reading.

The summary shows elapsed time, process CPU milliseconds, single-core utilization, physical and resident memory, CPU energy, instructions, cycles, wakeups and writes. It averages the run summaries with equal weights. Cumulative counters are differenced across the endpoints. Physical footprint and resident memory are separate measures and should not be added together. The cold-launch counters at second 5 already include work done before the first meter reading.

## Record another run

Use an Apple silicon Mac whose SDK provides `RUSAGE_INFO_V6` and its energy field. Keep the same monitors, menu bar settings, sampling interval and workload across builds. Quit any running copy first. The release comparison used six readouts, graphs and values together, and the default 10-second cadence. In a normal desktop session with Command Line Tools and a user-local installation, run the following from this directory.

```sh
clang -O2 -Wall -Werror meter.c -o /tmp/f1nch-meter
open "$HOME/Applications/F1NCH.app" --args --menu-bar-only
while ! pgrep -x F1NCH >/dev/null; do sleep 0.1; done
/tmp/f1nch-meter "$(pgrep -x F1NCH)" 185 > /tmp/f1nch-run.csv
python3 summary.py /tmp/f1nch-run.csv
```

Leave the dashboard and popover closed throughout. To measure the overview, reopen F1NCH, wait two seconds, then collect another 62 seconds to a separate file. Close the dashboard, wait two seconds and collect the same duration again. For the Low power run, select **Monitor → Sample Interval → 30 seconds · Low power** before quitting and repeating the menu bar measurement. Restore the previous interval afterward.

CPU frequency, system load, live network activity, caches, thermal state and the timing of SQLite commits can affect individual runs. A changing multi-monitor desktop is useful for reproducing real rendering costs but cannot isolate every source of variation. The raw CSV files contain counter readings and relative time only.
