# F1NCH 5.2 verification

Build 12 was tested on Apple silicon with macOS 27.3 on 22 December 2026. The packaged app ran from a local copy of a read-only mounted Universal disk image. It used separate storage for both telemetry and speed-test history.

## Live checks

- The packaged app collected live samples at five-second intervals. Selecting a CPU peak aligned the overview charts. Switching to Compute preserved the selected time and keyboard focus. Right Arrow advanced one sample. Sensors showed the new time and a live inventory. Escape returned to live readings.
- Searching for the monitor’s own PID found one row. The first reading showed memory and the next supplied CPU. The selection followed the running process across refreshes. **Show row** returned to it.
- A command-line build on the same Mac read the active network, received four gateway replies, reached the trace destination and completed one Cloudflare speed test. The saved result matched the returned JSON. Both the packaged CLI and the dashboard read the isolated result. No private network snapshots are included here.
- The 5.1 history writer at `1cec487` generated 720 minutes of fixture data, with two samples per minute. The 5.2 reader recovered all 720 means and exported 720 rows with 22 CSV columns. Missing GPU readings stayed empty and the process name stayed out of the export. The database checksum was unchanged by reading and export. The packaged app opened a separate copy, displayed the oldest point as a minute average and appended live data. SQLite reported a healthy database after a normal quit.

## Regression coverage

Run `Tests/run.sh` from the app directory. All ten suites passed.

| Coverage | Checks |
| --- | --- |
| History | Lazy reads, retention, rollback, corruption, partial minutes, exclusive SQLite locks during startup and archive expansion, retry and recovery beyond the raw window |
| Cadence and Sensors | Real sampler ticks, on-demand process scans and sensor inventory, 30-to-5-second baseline logic, simulated sleep and unavailable sensors |
| NetworkSnapshot and NetworkProbe | Live interface acquisition, dual-stack fixtures, loopback ping, parsing and cancellation |
| SpeedTest and SpeedHistory | Loopback HTTP transfers, malformed responses, timeouts, cancellation, concurrent writers, retention and recovery |
| Tray | Menu bar and popover readings, units, gaps, navigation and layout |
| Processes | Search totals, incomplete measurements, exact PID, stable selection, reused PIDs and narrow columns |
| Inspection | 40 pinned layouts, directional peaks, live deltas, private clipboard, keyboard focus, gaps, expiration and changes of range |

## Recorded UI checks

The [visual tour](Tests/Visual/run.sh) uses generated readings and a private pasteboard. The full tour verified 42 dashboard layouts, contrast in four appearances, chart and process interactions, network controls and menu bar behavior. The final recording contained 492 decoded frames. The separate speed-test tour contained 202. Both checked window minimization and cancellation on close. All frames passed the visible-content check.

## Limits

The disk image passed verification. The copied app matched the mounted bundle and passed strict signature verification for arm64 and x86_64. The build uses an ad-hoc signature. Intel hardware, earlier macOS versions, a physical sleep cycle, interactive VoiceOver, login after a reboot and Apple notarization were outside this run. The [5.1 performance comparison](Validation.md) does not measure 5.2.

The local history still uses one-minute means for older readings. Peaks report the highest plotted values. An expired individual sample cannot be recovered from its mean. The 24-hour retention window follows the system clock, so a large incorrect clock change can affect retention.
