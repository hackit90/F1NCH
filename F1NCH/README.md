# F1NCH 5.3

F1NCH is a native macOS system monitor for Intel and Apple silicon Macs running macOS Ventura 13 or later. Open it to see the dashboard. Closing the dashboard leaves the menu bar monitor running.

The half-circle button in the sidebar switches between **System**, **Light** and **Dark**. The app remembers the appearance and chart range. **Options** gives you access to sampling, readouts, login settings and CSV export.

## Menu bar

Click a readout to open the live panel. Shift-click to jump to its dashboard page. Control-click and choose **Menu Bar Readouts** to configure CPU, GPU, memory, disk, network and power. CPU, memory and power are visible by default. **Display Style** switches between graphs and values, graphs only, or values only. Hiding all six leaves a clickable finch. Each graph has a distinct shape and a palette for light and dark menu bars.

In the panel, teal and gold bars show user and system CPU time. The memory ring shows the used share of physical RAM. The pressure label reports the state from macOS. Storage bars show volume use alongside the available space. The network graph places upload above the line and download below it on the same scale. The last two sections show hardware temperatures, fan speed, system power and battery information where available.

Select a section to open its dashboard page. **View → Show Menu Bar Panel** (⇧⌘M) opens the panel from the dashboard. Choose **1m**, **5m** or **10m** to change the CPU, traffic and power graphs together. The panel remembers this choice until you quit. Its peak labels use only the selected time window. After a restart, older points can represent saved one-minute averages.

## Dashboard

| Page | What it shows |
| --- | --- |
| Overview | CPU and GPU, a used-versus-remaining RAM donut, current download and upload, disk and network history, memory pressure, thermal state and uptime. |
| Compute | User and system CPU time, GPU activity, per-core utilization, memory usage, wired and compressed memory, and swap. E and P distinguish efficiency and performance cores when macOS identifies the topology. |
| I/O | Startup-volume capacity, free space, combined disk activity, and receive and send rates for individual physical interfaces. |
| Network | Traffic history and interface rates, address and packet details, the connected Wi-Fi radio, gateway and route checks, a manual internet speed test and optional incoming TCP monitoring. Select the Network card on Overview to open this page. |
| Sensors | CPU and GPU temperature, internal system power, fan tachometers, the power source and a searchable inventory of hardware readings. A MacBook can show its battery percentage and charging state. |
| Processes | Search the readable process list by executable name or PID. Rank by CPU or resident memory. For an individual process, 100% CPU means one fully used core. |

Use **⌘1** through **⌘5** for Overview, Compute, I/O, Sensors and Processes. **⌘6** opens Network. **⇧⌘I** opens Incoming. **⌘F** searches the current list in Sensors or Incoming and opens process search from other views. Click a CPU, GPU or RAM card on Overview to open Compute. The miniature charts on the cards use the most recent three minutes. Hover over a history chart to inspect a time, or click and drag to pin a sample. The arrow keys step through readings. Home and End jump to the first and last samples. Escape clears the pin. Select **10m**, **1h** or **24h** to change the history range. The first reading establishes the baseline for CPU and transfer rates. Opening Processes immediately lists names, PIDs and memory. The next scheduled sample also shows CPU usage.

### Investigate a spike

1. Choose **Peaks** for the highest value of each plotted metric. On a wide dashboard, **Peak Moments** offers up to three shortcuts. For disk and network traffic, the direction with the higher peak comes first. Zero-only series stay in the full menu.
2. Choose a peak or click a chart. **Pinned** shows the readings at that time. **Live** shows the latest sample. **Change** subtracts the pinned reading from the live one. For example, a fall from 80% to 30% is −50 percentage points (pp). A dash means the reading is unavailable. **1 min avg** marks a minute average, which can hide a short spike.
3. Switch between Overview, Compute, I/O, Sensors and Network traffic to inspect the same moment. Use the arrow keys to move between samples. The CPU cores, sensor inventory, network interfaces and current status readings remain live. The selection clears when you leave the history views, change to a range that excludes the time or the selected sample expires.
4. Choose **Copy** for a tab-separated table with UTC timestamps, resolution, readings and changes. The table omits process names, machine details and network addresses. **Peaks** remains available while you compare. Choose **Live** or press Escape to clear the selection.
5. Click a legend label to isolate a line. The scale adjusts so you can see a small upload alongside a large download. On a focused chart, **1**, **2** and **3** toggle individual metrics. Escape clears the pin first, then the isolated line.

On smaller windows the controls use icons and the comparison switches to one metric per row. [See the compact layout](Previews/Comparison-Compact.png).

![Linked inspection at the CPU peak, using sample data](Previews/Peak-Moments.png)

### Follow a process

Open Processes with **⌘5**. Press **⌘F** and search by name, or enter `#423` to find only PID 423. A number without the # also matches names containing those digits. The totals cover all matching rows. A count such as **(2/3)** means two of three processes reported that metric. A new process needs a second reading for CPU usage. 100% CPU is one fully used core. Adding resident memory can count shared pages more than once.

Select a row to keep its current readings visible below the list. When the ranking changes, **Show row** scrolls to the selected process. F1NCH checks the PID, name and process start time on each update. The selection clears if the process exits or leaves the search results.

![Filtered processes with a selected row, using sample data](Previews/Processes.png)

## Network diagnostics

Open **Network** with ⌘6. Alongside traffic history, the page shows the connections macOS selected for IPv4 and IPv6, configured DNS servers and packet counters. The route includes IPv4 and IPv6 configuration methods and enabled global web proxy modes when available. Proxy hosts and scripts are omitted. Select an interface to inspect address prefixes, flags, MTU, reported link rate and packet errors. Turn on **More counters** for cumulative bytes, multicast packets, queue drops and Ethernet collisions. These totals can include traffic from before you launched F1NCH. The Wi-Fi view shows the associated radio’s channel, width, PHY mode, signal, noise, transmit rate and transmit power when the driver supplies them. Available SSID information depends on macOS privacy settings. **Copy connection JSON** copies a snapshot, including available network names and addresses. The live connection snapshot stays out of the SQLite history and CSV.

Under **Diagnostics**, the gateway check sends four echo requests and reports loss, mean round-trip time and RTT standard deviation. **Trace route** sends a single probe per hop on the IPv4 path to Cloudflare’s 1.1.1.1, up to twelve hops. Either check runs on demand. A silent intermediate router may still forward traffic.

The network features are implemented with the macOS frameworks. Stats’ network module and WiFiman Mobile informed the choice of radio and interface readings. Ping and traceroute use the utilities Apple ships with macOS. [Stats network reader](https://github.com/exelban/stats/blob/master/Modules/Net/readers.swift) · [WiFiman features](https://help.ui.com/hc/en-us/articles/205204150-Using-WiFiman) · [Apple network_cmds](https://github.com/apple-oss-distributions/network_cmds)

Choose **View → Show Speed Test** (⇧⌘T) to open the page. No measurement begins until you press **Start speed test**. The chart lets you track live download, upload and HTTP latency samples against Cloudflare. The test warms the connection, measures the median idle response time and jitter, then runs three concurrent HTTPS flows per direction. Transfer sizes increase from 100 KB to 25 MB per flow. The ramp stops when the rate stabilizes, a batch takes long enough, or the payload reaches the fixed budget of less than 250 MB per test. Throughput uses the 90th percentile of the final batch’s full measurement windows when enough are available and the batch average otherwise. Loaded latency is the median of HTTP probes during moving download data or in-flight upload requests. If a phase yields no overlapping sample, its loaded latency remains unavailable. Jitter is the mean absolute change between consecutive idle measurements.

This measures application throughput along the path to Cloudflare’s edge, with overhead from the browser-style HTTP transfers. Endpoint, route, connection reuse and methodology affect comparison with other services. [Cloudflare reference implementation](https://github.com/cloudflare/speedtest) · [IAB workshop report on end-user measurements](https://www.rfc-editor.org/rfc/rfc9318)

**History** shows up to 150 completed measurements and lets you select a result and compare it with the previous test from the same method. Failed and cancelled runs leave the history intact. Click a point on the history chart or use the left and right arrow keys to switch tests. **Copy result** copies the selected result as JSON. The archive is stored locally in `~/Library/Application Support/Studio Gauge/speed-tests.json` and shared by the dashboard and CLI. Tests run with 4.0 did not create history entries.

Agents can read JSON with `--network-json`, `--check-gateway`, `--trace-route`, `--speed-test` and `--speed-history` on the F1NCH executable. The optional `studio-gauge-network` Codex skill is in `Contents/Resources/Skills` inside the app and in the source tree under `Skills`. Copy its folder to `~/.codex/skills` to activate it for future chats. If you already use the Fluxfinch helper, update it from this release so it finds the renamed executable. The helper also accepts `F1NCH_APP` for a custom install path and falls back to older bundles.

## Incoming connections

Open **Network → Incoming** (⇧⌘I). **Monitor** starts off. While this view is visible, turning it on checks local TCP socket metadata every two seconds. Monitoring pauses and clears the list when the view is hidden. It starts with a fresh baseline on return. Closing the dashboard turns monitoring off. F1NCH stores no socket history and includes no socket details in exports.

- **Listening** shows ports awaiting connections. A local listener can still be unreachable from another computer. **Include localhost** adds traffic within this Mac.
- **Likely inbound** matches an established connection to a listener in the same process with a compatible local address and port. Direction is inferred. macOS may hide processes, and very short connections or sessions handed to another process may be missed.
- **New** marks sockets first seen after the initial check. Search by process, PID, address or port. Select a row to inspect its endpoints and first observation time.

### Block an app

Select an eligible row and choose **Block App…** or use **Block an App…** with no selection. Check the exact app path and confirm. macOS asks for administrator authorization. F1NCH supports the main executable of a third-party app installed in Applications or your home Applications folder. System services, helpers, shared command-line tools and F1NCH itself are excluded.

The [macOS application firewall](https://support.apple.com/guide/mac-help/mh11783/mac) controls new incoming connections to the entire app across ports and users. It cannot target one peer or an individual TCP session here. If the firewall is off, Block All is on or rules cannot be read reliably, F1NCH disables edits. **Firewall Settings…** opens System Settings. F1NCH never changes global firewall settings.

A verified rule means macOS reported the requested configuration. Existing connections may continue. **Quit App…** separately asks a supported desktop app to quit. Save your work first. This can close all its windows and connections. The app may decline.

A block stays in effect when monitoring stops. **Undo Block…** restores the previous Allow rule or removes the rule F1NCH added. Choose the app if several rules are available. Once you close the dashboard, use System Settings → Network → Firewall → Options to review or remove a rule. If the app reports that verification failed, check the rule there before retrying.

## Sampling and storage

Choose **Options → Sample Interval**. The default is **10 seconds**. Choose **5 seconds** for shorter events or **30 seconds · Low power** for fewer updates. The latter applies to the dashboard and menu bar and can miss short spikes. The dashboard, menu-bar readouts and popover share the same collector. Opening a view or changing the chart range reads the available samples. Process enumeration runs only when the Processes page is visible. The app releases its dashboard on close and builds it again on demand.

System power is read from the Mac’s internal sensor on each sample. Fan RPM, temperatures, battery, thermal state and mounted local volumes refresh on the first sample at least 30 seconds after the preceding sensor pass. Network mounts, hidden system volumes and duplicate boot-volume entries are excluded. The temperature readings are the hottest reported supported zone in each CPU or GPU group. The wattage is the Mac’s internal estimate of electrical power at the sample time. Measuring the entire setup at the outlet, including external displays and power supply losses, requires a plug-in meter. A dash indicates an unavailable measurement or an initial baseline. Available sensors differ by chip, model and macOS release.

The Sensors inventory lists the available SMC and built-in HID readings with their hardware identifiers, groups, units and fan limits. Search by name, group, case-sensitive hardware key or unit such as **W**, **°C**, **RPM**, **V** or **A**. **Min** and **Max** show the range of observed values in the same unit as Current. **Reset range** starts a fresh range for all channels. F1NCH can also show fan targets and internal battery voltage, current and temperature when reported. Additional readable numeric SMC channels appear under Other with **Inferred unit**. Their units are estimates based on the key family and encoding. They never feed CPU, GPU or system power summaries. Sensor access is read-only. Supported Macs can report processor zones, storage and power-management temperatures, voltage, current and DC input power. Some models expose only a subset. Opening Sensors requests the full inventory immediately. Leaving it releases the inventory. The menu bar and history continue collecting the summary readings.

Recent samples retain roughly ten minutes of detail in memory. SQLite retains up to 24 hours of per-minute aggregates in `~/Library/Application Support/Studio Gauge/history.sqlite3`. Each completed minute is saved on the next tick. A normal quit also saves the partial minute. The app loads older chart data on demand and drops it when the chart closes. Sleep and stopped sessions create gaps. The stable bundle identifier, preferences domain and storage paths preserve Fluxfinch and Studio Gauge histories. Newly introduced metrics begin at the first supporting observation.

**Monitor → Export History…** saves local CSV with UTC timestamps, sample resolution, resource utilization, throughput, memory breakdown, load, temperature, system power and battery percentage where available. Older samples leave newly introduced columns empty. Process names and PIDs are used by the live process view. All monitoring and history storage run locally.

## Install from the disk image

Open the Universal DMG and drag **F1NCH** onto **Applications**. When updating, quit the running monitor before copying F1NCH. If upgrading from Fluxfinch or Studio Gauge, use the same Applications folder and remove the previous app after confirming that F1NCH opens. Eject the image and open the installed app from Finder. The app uses your existing preferences and local history and can start at login from the Monitor menu.

A local ad-hoc build can trigger an unidentified-developer notice after downloading. macOS provides a per-app approval on eligible devices; managed Macs follow their organization’s policy. [Apple’s first-open instructions](https://support.apple.com/102445)

## Build and run

The project uses Swift, AppKit, Mach, IOKit, SQLite and the system-provided ps. Building requires Apple’s Command Line Tools and an SDK/toolchain supporting arm64 and x86_64. Both slices use the minimum deployment version declared in Resources/Info.plist. The release notes describe the checks and their limits.

```sh
./build.sh
open "build/F1NCH.app"
```

For installation on the current account, quit any running copy first, then use the following commands from the source directory.

```sh
./build.sh "$HOME/Applications"
open "$HOME/Applications/F1NCH.app" --args --enable-login
```

Both the app and image can be rebuilt from this source.

```sh
./package-dmg.sh
```

The default build uses a local ad-hoc signature and the hardened runtime. For a Developer ID release, set `STUDIO_GAUGE_SIGN_IDENTITY` to a Developer ID Application identity in your keychain. To submit and staple the finished disk image, also set `STUDIO_GAUGE_NOTARY_PROFILE` to an existing notarytool keychain profile. The packaging script checks that the app has both architecture slices and verifies the disk image before publishing it. The ad-hoc build keeps the packaging process local. [Apple’s distribution guide](https://developer.apple.com/macos/distribution/)

A login launch starts in the menu bar. For a manual menu-bar-only launch, quit the existing instance and pass `--menu-bar-only` after `--args`. Click the tray panel's dashboard button or reopen the app from Finder to show the window.

## Verification

See the [5.1 validation report](Validation.md) and [measurement instructions](Tests/Performance/README.md) for the performance comparison.

Use `--sensors-json` for a one-time inventory of available hardware readings, fan speeds, temperatures and power. It omits process names, volume names and network addresses. The broader `--sample` report includes CPU and memory leaders.

```sh
"$HOME/Applications/F1NCH.app/Contents/MacOS/F1NCH" --sensors-json
"$HOME/Applications/F1NCH.app/Contents/MacOS/F1NCH" --sample
"$HOME/Applications/F1NCH.app/Contents/MacOS/F1NCH" --login-status
```

The regression runner builds thirteen suites in a temporary directory. It needs a logged-in Mac, Python 3 and the same Swift toolchain as the application. The network suites read local configuration and use loopback for probes and HTTP transfers. Incoming uses isolated IPv4 and IPv6 sockets. Firewall and Protection simulate authorization, rule changes and quitting. They never change the system firewall or quit a running app. The cadence test waits for real samples. To run all suites or just the interaction tests, use the following commands from this directory.

```sh
Tests/run.sh
Tests/run.sh Inspection Processes
```

See the [5.2 validation notes](Validation-5.2.md) for coverage and limitations.

The visual UI test captures the app windows using ScreenCaptureKit, draws the system-hosted menu bar button from its live view and encodes an H.264 movie with AVFoundation. The test uses generated sample data in a separate app with its own settings. On macOS 14.4 or later, from the project directory run `Tests/Visual/run.sh /tmp/F1NCH-UI-Test.mp4` with a new output path. Set `SG_QA_TOUR=speed` for the focused speed-test and history tour. For stills, point `F1NCH_QA_IMAGES` at a new, empty directory. The full tour checks contrast in four appearances and the layout of every dashboard page at seven window sizes.

## References and notices

F1NCH is released under the [MIT License](../LICENSE). Both the app and the disk image include `LICENSE.txt` and `ThirdPartyNotices.txt`.

The dashboard and compact menu-bar readouts draw on iStat Menus and Stats. The menu-bar panel takes its layout cues from the supplied screenshot, the MacStories review and Peyton’s demonstration. The process view uses the system process utility to read services with restricted process counters, an approach also used by macmon. Layout and tabular typography draw on Unslop UI Polish. [iStat Menus](https://bjango.com/mac/istatmenus/) · [MacStories review](https://www.macstories.net/news/istat-menus-6-released/) · [Peyton’s video review](https://www.youtube.com/watch?v=O14so1Hh1P0) · [Stats](https://github.com/exelban/stats) · [macmon](https://github.com/vladkens/macmon) · [Unslop UI Polish](https://github.com/SmolnikovResearch/unslop/blob/main/SKILL.md)

Sensor key mappings reference Stats. The SMC read interface references swift-soc-metrics. The source package and app bundle include both upstream MIT notices in `Resources/ThirdPartyNotices.txt`. [Stats sensor catalog](https://github.com/exelban/stats/blob/78482c84ba461677305cd3a57142a0c12b4e461d/Modules/Sensors/values.swift) · [swift-soc-metrics](https://github.com/GoodOlClint/swift-soc-metrics/tree/7454da9c72d420e602e54fa07aa23885de574961)
