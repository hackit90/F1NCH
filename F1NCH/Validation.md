# F1NCH 5.1 release checks

Build 11 ran on a Mac Studio with an Apple M4 Max, 64 GiB of memory and macOS 27.2.1 on 20 December 2026. The comparison uses the installed 5.0 build 10 from `f5a24be` and the installed 5.1 build 11 from `0eab9c1`.

[Interactive comparison](../F1NCH-5.1-Performance.html) · [Run the measurements](Tests/Performance/README.md) · [Raw process counters](Tests/Performance/results)

## Menu bar only

Each version ran twice from a fresh launch with all six menu bar graphs and values visible. Sampling stayed at ten seconds. The dashboard and panel stayed closed. The external meter sampled the app once per second. The table averages both runs for each version from second 5 to second 180. Each window included 17 scheduled updates.

| Per 175 seconds | 5.0 | 5.1 | Change |
| --- | ---: | ---: | ---: |
| Average CPU, one logical core | 0.209% | 0.155% | −25.9% |
| CPU time | 365.1 ms | 270.7 ms | −25.9% |
| Median physical footprint | 19.99 MiB | 14.55 MiB | −27.2% |
| Median resident memory | 90.88 MiB | 72.54 MiB | −20.2% |
| CPU energy | 70.2 mJ | 31.5 mJ | −55.1% |
| Instructions | 1,033.3 million | 590.9 million | −42.8% |
| Interrupt wakeups | 157.5 | 120.5 | −23.5% |
| Disk writes | 162 KiB | 222 KiB | +37.0% |

**Write timing matters.** Version 5.0 wrote once in the first second, then twice in the measurement window. All three 5.1 writes fell inside the window. From second 0 to second 180 both versions averaged 222 KiB of disk writes. Logical writes over those 180 seconds increased from 162 to 212 KiB. The history tests check that a completed minute is saved once and that quitting saves a partial minute.

## Optional Low power setting

In a separate menu-bar-only launch, the installed 5.1 app sampled every 30 seconds with the same six graphs and values. This single 175-second observation captured 5 scheduled updates. The comparison column averages the two normal 5.1 runs. A longer interval can miss short spikes. The original ten-second setting was restored.

| F1NCH 5.1 | Every 10 seconds | Every 30 seconds |
| --- | ---: | ---: |
| Average CPU, one logical core | 0.155% | 0.052% |
| CPU time | 270.7 ms | 91.0 ms |
| Median physical footprint | 14.55 MiB | 14.47 MiB |
| CPU energy | 31.5 mJ | 10.1 mJ |
| Interrupt wakeups | 120.5 | 37.0 |

## Opening and closing the dashboard

These are single 60-second observations of each version, using the live overview at 1120 × 724 with one hour of history. The last two columns measure the same process after closing the dashboard. A process that previously opened the dashboard can retain framework allocations and caches.

| Metric | 5.0 open | 5.1 open | 5.0 closed | 5.1 closed |
| --- | ---: | ---: | ---: | ---: |
| Average CPU, one logical core | 0.401% | 0.376% | 0.220% | 0.183% |
| CPU time | 240.7 ms | 225.5 ms | 132.0 ms | 109.5 ms |
| Median physical footprint | 72.88 MiB | 62.61 MiB | 48.17 MiB | 41.70 MiB |
| Median resident memory | 144.88 MiB | 121.58 MiB | 147.84 MiB | 130.05 MiB |
| CPU energy | 285.9 mJ | 197.9 mJ | 17.7 mJ | 12.1 mJ |
| Interrupt wakeups | 100 | 89 | 65 | 57 |
| Disk writes | 92 KiB | 92 KiB | 0 KiB | 64 KiB |

Both dashboard windows included six updates. After closing, the 5.0 window captured five updates and 5.1 captured six. A 64 KiB disk write in 5.0 was already included in the first reading at second 1. The corresponding 5.1 write occurred at second 56. Both post-close recordings show 64 KiB if measured from second 0.

During the live checks, selecting a CPU peak in the installed app pinned all three charts to the same time. Returning to live readings, opening the 42-entry sensor inventory and displaying both saved speed tests worked. No external transfer was initiated.

## How to interpret these results

The physical footprint and resident memory figures are separate views of memory use. Each is the median over the recorded window. The [XNU Recount energy counter](https://github.com/apple-oss-distributions/xnu/blob/main/doc/observability/recount.md) measures CPU energy attributed to the F1NCH process. Display power, WindowServer, other processes and whole-system energy are outside its scope. These measurements cannot predict battery life.

The measurements ran sequentially on a working desktop. Build tasks and isolated UI recording overlapped some samples. Clock speed, network activity, history content and system load varied. The 5.0 energy measurements were 85.4 and 55.0 mJ. The 5.1 measurements were 31.0 and 32.0 mJ. The 5.0 overview stayed open longer before closing because the initial keyboard close command needed a retry through Accessibility. Treat the shorter window comparisons as observations on this machine. A longer randomized trial would better quantify variability.

## Design decisions

[Bjango’s iStat Menus overview](https://bjango.com/mac/istatmenus/) and [release history](https://register.bjango.com/mac/istatmenus/versionhistory/) informed the review of dense graphs, compact layouts and history controls. F1NCH focuses on inspecting a spike quickly. Peak Moments locates the highest readings, a shared time selection lines up the visible charts, and selecting a legend item isolates that series. The menu bar panel has its own 1, 5 and 10 minute ranges. This comparison covers F1NCH versions only.

[Apple’s timer guidance](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/power_efficiency_guidelines_osx/Timers.html) and [App Nap guidance](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/power_efficiency_guidelines_osx/AppNap.html) informed scheduling and visibility checks. One collector serves the menu bar and dashboard. The app avoids redundant redraws, caches menu graphics by scale and appearance, shares hardware access and defers full sensor inventories, process scans and older history until needed. Closing a chart releases its extra history. The live menu bar continues to receive summary readings.

## Upgrade and verification

The Universal disk image passed verification and mounted read-only. The installed app matched the release bundle. The SQLite integrity check passed and the database held 1,441 minute records immediately after the upgrade. Both saved speed tests remained byte-identical. The six readouts, ten-second interval, appearance and range settings survived the update. Start at Login remained enabled. A full logout and login was outside the test.

All eight [command-line suites](README.md#verification) passed. They cover archive persistence, sample cadence, tray layouts, network snapshots, probes, loopback speed tests, concurrent history writers and hardware sensors. The live hardware suite detected 39 sensors and two fans.

The native visual tests used generated readings and a private clipboard. All 42 dashboard layouts passed panel and header overlap checks, from 570 × 430 to 1280 × 800. The palette test required a minimum contrast ratio of 4.5 to 1 for the tested foreground and background pairs. The translucent menu bar also depends on the desktop underneath it. The tests also covered light and dark palettes, increased contrast, compact navigation, peak selection, keyboard control, isolated series, tray ranges, offline states, cancellation, minimization and reopening. The recorder verified visible content by decoding every frame at 1440 × 960.

| Local H.264 recording | Scenes | Decoded frames | Duration |
| --- | ---: | ---: | ---: |
| F1NCH-5.1-UI-Test.mp4 | 93 | 873 | 91.23 s |
| F1NCH-5.1-Speed-Test.mp4 | 31 | 579 | 59.79 s |

## Distribution

Both arm64 and x86_64 slices declare macOS 13.0 and passed strict signature verification. The linker warned that the local Swift parameter-pack compatibility archive lacks an x86_64 slice. The Intel executable linked and had no unresolved pack symbols. Only the Apple silicon build ran here. Intel, macOS 13 and physical MacBook battery operation remain untested.

The local build uses ad-hoc signing and the hardened runtime. It has no Developer ID signature or Apple notarization. Gatekeeper can block a quarantined download.

The public disk image was rebuilt from a clean source archive to include the MIT license and third-party notices on the volume and inside the app. The Swift sources match the measured build. The image passed verification and mounted read-only. Both license files matched the repository and both code signatures passed strict verification.

The SHA-256 digest of the public `F1NCH-5.1-universal.dmg` is `c082a37b550b1b1f85aaea3eefa717510bfe4940a33201eb92ab705e80e13071`. The earlier local image used for the benchmarks had digest `f748a16825efbc088d05f1a9a39aba1c23316e7714effd30ac61fcfc5c1a3c61`.
