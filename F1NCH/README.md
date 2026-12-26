# F1NCH 5.4 user guide

[Latest release](https://github.com/hackit90/F1NCH/releases/latest) · [Quick start](../README.md#quick-start) · [Command line](CLI.md) · [Release checks](Validation-5.4.md) · [Project home](../README.md)

This guide covers the [5.4 source build](#build-and-run). The [5.3 download](https://github.com/hackit90/F1NCH/releases/tag/v5.3) predates menu bar temperatures, sensor favorites and interface meters.

F1NCH runs on macOS 13 or later on Apple silicon and Intel. Open the dashboard to investigate a spike or click a reading in the menu bar for a quick check. Closing the dashboard leaves the menu bar monitor running. Choose **Quit F1NCH** to stop it.

[Install](#install-from-the-disk-image) · [Menu bar](#menu-bar) · [Dashboard](#dashboard) · [Sensors](#sensors) · [Network](#network-diagnostics) · [Incoming](#incoming-connections) · [Data and privacy](#sampling-and-storage) · [Troubleshooting](#troubleshooting) · [Build](#build-and-run)

## Install from the disk image

1. Download the Universal DMG and **SHA256SUMS.txt** under **Assets** on the [release page](https://github.com/hackit90/F1NCH/releases/latest). Follow the verification steps for your version before opening the image.
2. Quit the running monitor. Drag **F1NCH** to **Applications** or your home Applications folder. For an upgrade, use the same folder as your current installation.
3. Eject the image and open the installed app. If you used Fluxfinch or Studio Gauge, check your preferences and history before removing the old app. F1NCH keeps the same data locations.

The download uses an ad hoc signature and has no Apple notarization. If macOS blocks it, review [Apple’s first-open guidance](https://support.apple.com/102445). Managed Macs may have additional restrictions.

**Start at Login** is optional. Choose **Monitor → Start at Login** to change it. If approval is pending, choose **Approve Login Item in Settings…**. A login launch opens the menu bar monitor without showing the dashboard.

## Menu bar

| Action | Result |
| --- | --- |
| Click a reading | Open the [live panel](Previews/Menu-Bar.png). |
| Shift-click a reading | Jump to the related dashboard page. |
| Right-click, Control-click or Option-click | Open settings for readouts, sampling, export and startup. |
| **View → Show Menu Bar Panel** (⇧⌘M) | Open the panel from the dashboard. |

Right-click a reading and open **Menu Bar Readouts**. CPU usage, memory and system power appear by default. You can also show GPU usage, disk I/O, network traffic, CPU temperature and GPU temperature. Choose **Display Style** for graphs, values or both. If you hide every reading, click the finch icon to open the panel.

**CPU Temperature** and **GPU Temperature** show the hottest supported processor zone for each chip in °C. Shift-click either readout to open Sensors. A dash means no current reading is available. Adding a readout uses the temperatures F1NCH already samples.

The CPU chart separates user and system time. The memory ring shows the used share of physical RAM alongside the macOS pressure level. Network upload appears above the line and download below it on the same scale. Temperature, fan and battery readings depend on the Mac.

Select **1m**, **5m** or **10m** in the live panel to change the CPU, traffic and power graphs together. Peaks use the selected window. The panel remembers this choice until you quit. After a restart, older points can represent one-minute averages.

## Dashboard

Use the half-circle button in the sidebar to switch between **System**, **Light** and **Dark**. F1NCH remembers the appearance and the chart range.

| Shortcut | Page | What to check |
| --- | --- | --- |
| ⌘1 | Overview | [Compare a peak with the current sample](#investigate-a-spike). Check memory pressure, thermal state and uptime. |
| ⌘2 | Compute | CPU and GPU usage, per-core activity, wired and compressed memory, and swap. E and P identify efficiency and performance cores where available. |
| ⌘3 | I/O | Startup volume space, disk activity and network rates for physical interfaces. |
| ⌘4 | [Sensors](#sensors) | Temperatures, power, fans, battery readings and observed ranges. |
| ⌘5 | [Processes](#follow-a-process) | Search by executable name or PID and rank by CPU or resident memory. |
| ⌘6 | [Network](#network-diagnostics) | Traffic, interfaces, Wi-Fi, diagnostics, [Speed Test](#speed-test) and [Incoming](#incoming-connections). |
| ⇧⌘T | Speed Test | Open the page without starting a transfer. |
| ⇧⌘I | Incoming | Open the page without turning on socket monitoring. |
| ⌘E | [Export History…](#what-you-can-export) | Save the available history as CSV. |

**⌘F** focuses the filter on Sensors or Incoming. With incoming monitoring off, it focuses the switch and leaves it off. From other views it opens process search.

Click a CPU, GPU or RAM card on Overview to open Compute, or the Network card for traffic. The miniature graphs show the last three minutes. A first sample establishes the baseline for rates. Select **10m**, **1h** or **24h** for the main charts. Hover to inspect a moment, click or drag to pin, and use the arrow keys to step. Home and End jump to the first and last samples.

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

Click the CPU or resident memory column heading to put the highest values first. Select a row to keep its current readings visible below the list. When the ranking changes, **Show row** scrolls to the selected process. F1NCH checks the PID, name and process start time on each update. The selection clears if the process exits or leaves the search results.

![Filtered processes with a selected row, using sample data](Previews/Processes.png)

## Sensors

Open **Sensors** (⌘4) to request the full inventory. Leaving the page stops collecting the detailed inventory. Summary readings continue for the menu bar and history. The inventory reads the Mac’s system management controller (SMC), built-in thermal sensors and available battery measurements. It never writes fan speeds or sensor settings.

![Example sensor inventory with a starred processor sensor and fan, current readings and observed ranges](Previews/Sensors.png)

Click the star beside a sensor, or select its row and press **⌘D**. Turn on **Favorites** to show only starred rows. Group and search filters still apply. Click the star again to remove a favorite. F1NCH saves only the sensor keys in local preferences. It remembers a favorite even when that sensor temporarily disappears.

1. Choose a group or keep **All groups**. The search applies within the selected group.
2. Press **⌘F** and type a name, a hardware key or a unit. A matching four-character key uses exact case. Unit searches accept `°C`, `W`, `A`, `V`, `RPM` and `%`. General text searches ignore case.
3. Read **Min** and **Max** in the same unit as **Current**. These are observed values while the inventory was open. Fan limits printed below a sensor name describe its hardware range.
4. Choose **Reset all ranges** before starting a workload to compare it with the current readings. This resets all channels, including filtered ones. Closing the dashboard discards the observed ranges.

**Inferred unit** marks additional numeric SMC channels under **Other**. F1NCH estimates their units from key families and encodings and excludes them from CPU, GPU and system power summaries. The CPU and GPU temperatures use the hottest supported zone in each group. Power is the Mac’s internal estimate. Displays and other equipment require separate measurement at the outlet.

Hardware support varies by model and macOS version. Some Macs also report target fan speeds, battery voltage, current and temperature. A dash means the value is unavailable or still needs a baseline. [Read a sensor-only JSON snapshot](CLI.md#local-reports).

## Network diagnostics

Open **Network** (⌘6). In a narrow window, **Connection**, **Diagnostics** and **Speed Test** are labelled **Link**, **Tests** and **Speed**.

| Tab | What to look for |
| --- | --- |
| Traffic | Live receive and send rates. Pin a sample to compare traffic with CPU or disk activity. |
| Connection | Check the primary interface, gateway and configuration method separately for IPv4 and IPv6. Review DNS and global web proxy modes. Proxy hostnames and scripts are omitted. |
| Wi-Fi | Check the connected radio’s signal, noise, channel, width, PHY mode, security and transmit power when available. A connected radio can coexist with Ethernet as the default route. |
| Diagnostics | Test the gateway or trace the IPv4 path to Cloudflare. Both actions send traffic on request. |
| [Speed Test](#speed-test) | Compare idle and loaded latency, download and upload results. |
| [Incoming](#incoming-connections) | Check visible TCP ports and review app-wide firewall rules. |

### Read interface counters

Select an interface under **Connection** for its addresses and prefix lengths, flags, MTU, reported link rate and packet errors. Choose **More counters** for byte totals, multicast packets, queue drops and Ethernet collisions when available.

![Example Wi-Fi meter showing 47.1 MiB received and 2.3 MiB sent since the selected start time](Previews/Connection.png)

Counters can include traffic from before F1NCH opened. Compare the same interface before and after a workload. A lower value can mean a reset, so start a new comparison. The Wi-Fi transmit rate is a negotiated link rate in Mbit/s. Traffic shows observed bytes per second. Speed Test measures application throughput in Mbps.

### Measure data usage

1. Open **Network → Connection**, select an active interface and click **Start meter**. Wait for the first fresh reading before starting the transfer you want to measure.
2. Read **Meter received** and **Meter sent**. The totals include all traffic on that interface, including background traffic from other apps. Click the circular arrow next to **Updated** to update the totals between samples.
3. **Reset meter** starts again from a fresh reading. **Clear meter** (× in compact windows) removes the selected measurement. You can measure another interface separately. Closing the dashboard clears all meters.

The meter reads local byte counters without sending test traffic. When you return to this page, the next reading includes traffic since the meter started, even while the page was hidden. A brief interruption between readings can go undetected if counters have already caught up. If F1NCH observes the interface going down, disappearing or reporting a lower counter, it stops that measurement. Start a new one after reconnecting. Meter totals stay out of the saved history and connection JSON.

### Check the route

- **Test gateway** sends four echo requests to the selected numeric gateway. It reports packet loss, mean round-trip time and the standard deviation of those times.
- **Trace route** sends one probe per hop toward Cloudflare’s `1.1.1.1` over IPv4, up to twelve hops. A silent router may still forward traffic. Look for replies on later hops.

Ping and traceroute use the utilities included with macOS. See [Apple network_cmds](https://github.com/apple-oss-distributions/network_cmds) and the [Stats network reader](https://github.com/exelban/stats/blob/master/Modules/Net/readers.swift).

### Speed test

Choose **View → Show Speed Test** (⇧⌘T), then **Start speed test**. A full run can transfer **242.1 MB of generated payload** across both directions, before protocol overhead. The test uses HTTPS to Cloudflare. Consider your data allowance before starting.

Minimizing the window lets a running test continue. **Cancel speed test**, switching away from the page, a detected connection change or closing the dashboard stops it. Failed and cancelled runs leave earlier results intact.

Open **History** to inspect up to 150 completed tests. Select a point or use the left and right arrow keys. F1NCH compares the selected measurement with the previous test using the same method. **Copy result** puts the selected result on the clipboard as JSON. [See the sample speed test](Previews/Speed-Test.png).

<details>
<summary>How throughput, latency and jitter are measured</summary>

The test warms the connection, takes six idle probes and runs three concurrent HTTPS transfers per direction. Batches grow from 100 KB to 25 MB per flow. The ramp stops when the rate stabilizes, a batch takes long enough or it reaches the last size.

Throughput uses the 90th percentile of the final batch’s full measurement windows after startup when enough are available. Otherwise it uses the batch average. Idle latency is the median warmed HTTP response time. Jitter is the mean absolute change between consecutive idle measurements.

Loaded latency is the median of probes overlapping moving download data or in-flight uploads. Without an overlapping probe the field stays unavailable. Test endpoint, path and method affect results. [Cloudflare reference implementation](https://github.com/cloudflare/speedtest) · [IAB workshop report](https://www.rfc-editor.org/rfc/rfc9318)

</details>

## Incoming connections

Open **Network → Incoming** (⇧⌘I). The page reads the macOS firewall status and, when available, its app rules about every ten seconds while visible. **Monitor** starts off. You can review the firewall or choose an app without starting socket monitoring.

Turn on **Monitor** to check local TCP socket metadata every two seconds. F1NCH looks up accessible processes and their sockets. It does not read packet contents. Hiding the view pauses monitoring and clears the rows. Returning starts a fresh comparison if monitoring was enabled. Closing the dashboard turns it off.

![A new connection to the fictional Photo Desk app, shown with example addresses and app-wide controls](Previews/Incoming.png)

| Label | Meaning |
| --- | --- |
| Listening | The process has a local port waiting for connections. Reachability from another computer is unknown. |
| Likely inbound | An established TCP connection matches a listener in the same process by local port and compatible address. This is an inference. |
| New | An active socket first seen after the initial check. The row disappears when the socket is no longer observed. |
| First seen | The time F1NCH first observed this socket in the current view. |
| Include localhost | Include connections within this Mac. The counts reflect this choice, even if a search narrows the rows. |

Select a row to see the PID and full endpoints at the bottom. You can search by process, PID, address or port. macOS can restrict which processes are visible. Brief connections and sessions handed to another process may go unseen. This view covers TCP only.

### Block an app

A block applies to **new incoming connections across the whole app**, including its other ports and users. It does not isolate one peer or end a particular session. Existing connections may continue. F1NCH never turns the global firewall on or off.

1. Select an eligible process and choose **Block App…**. With no row selected, choose **Block an App…** to pick an installed app.
2. Check the exact app path. Note whether the app has an Allow rule or no rule. Cancel if the app is different from the one you intended.
3. Confirm and authorize the change with macOS. F1NCH rechecks the firewall mode, rules and executable identity, then reads the rule back. **Block rule verified** means macOS reported the requested setting. It does not prove a remote connection attempt failed.
4. To reverse the change, choose **Undo Block…** before closing the dashboard. If multiple rules are available, choose the app. Undo restores its previous Allow rule or removes the rule F1NCH added.

**Rules persist after monitoring stops.** After closing the dashboard, open **System Settings → Network → Firewall → Options**. Restore the previous Allow setting. If there was no rule, remove only the entry F1NCH added. If F1NCH cannot verify a change, check the actual setting there before retrying. [Apple’s firewall settings](https://support.apple.com/guide/mac-help/mh11783/mac)

**Quit App…** is separate. It asks a supported desktop app to quit and does not change the firewall. Save your work first. Quitting can close all of the app’s windows and connections, including outgoing connections. The app may decline.

## Sampling and storage

Choose **Options → Sample Interval**. The dashboard and menu bar share the same collector. The default is **10 seconds**. Choose **5 seconds** for shorter events or **30 seconds · Low power** for fewer updates. Even the shortest interval can miss brief spikes.

System power updates on each sample. Temperature, fans, battery, thermal state and mounted local volumes refresh on the first sample at least 30 seconds after the previous pass. Network mounts, hidden volumes and duplicate startup-volume entries are excluded. Socket checks use the separate interval described under [Incoming](#incoming-connections).

| Data | Where it goes |
| --- | --- |
| Chart history | About ten minutes of recent samples in memory. Up to 24 hours of one-minute aggregates in `~/Library/Application Support/Studio Gauge/history.sqlite3`. A normal quit also saves the partial minute. |
| Speed tests | Up to 150 completed measurements in `~/Library/Application Support/Studio Gauge/speed-tests.json`, shared by the app and CLI. Results can include timestamps and the test endpoint. |
| Process rankings | Collected for the visible Processes page. Process names and PIDs stay out of chart history. The separate `--sample` report can print them. |
| Interface details and sensor inventory | Live details stay out of chart history. Summary rates, temperatures, internal power and battery percentage can enter history. |
| Incoming TCP | Visible sockets are held in memory. No saved socket history, packet capture or socket list in CSV. Firewall rules are saved by macOS. |

Older history loads on demand. Sleep or a stopped app can leave gaps. The **Studio Gauge** directory name preserves existing histories across upgrades.

### What you can export

- **Monitor → Export History…** (⌘E) saves the available history for up to 24 hours, regardless of the visible chart range. CSV rows use UTC and identify `sample` or `minute_mean`. Missing readings leave blank fields.
- **Copy** in a pinned comparison copies a tab-separated table. Like the history CSV, it omits process names and network addresses.
- **Copy connection JSON** can include a Wi-Fi name, local addresses, gateways and DNS servers. Review it before sharing. Proxy hosts and scripts are excluded.
- [Command-line reports](CLI.md) vary in scope. Use `--sensors-json` when you only need hardware readings. Avoid posting raw diagnostic output on public issues.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| No sensor values or a missing unit | Turn off **Favorites**, choose **All groups**, clear the search and wait for a sensor pass. Model and driver support vary. An inferred channel may lack a component name. |
| Wi-Fi name unavailable | macOS filters the name. Other radio measurements may still work. F1NCH does not request location access or scan nearby networks. |
| A CPU entry has no percentage | Wait for a second sample from the same process. |
| Incoming is empty | Check **Monitor**, the selected tab, search and **Include localhost**. Keep the window visible. |
| Block is unavailable | Check **Firewall Settings…**. Edits are disabled when the firewall is off, Block All is active or rules cannot be verified. Choose a third-party app in `/Applications` or `~/Applications`. Its main executable must be identifiable. System apps, nested helpers, standalone tools and F1NCH are excluded. |
| A speed test has no loaded latency | The transfer may have completed between probes. Check the saved throughput and the idle measurement separately. |
| The history storage warning appears | Open **History Storage Issue…** for the reported error. Preserve the database while investigating. |

## Build and run

Use Apple’s Command Line Tools with a Swift toolchain and SDK supporting arm64 and x86_64. These commands start in the repository root, the directory containing `LICENSE`. The [project README](../README.md#build) includes the clone command.

```sh
./F1NCH/build.sh
open F1NCH/build/F1NCH.app
```

For a user-local installation, quit the running app first and use `./F1NCH/build.sh "$HOME/Applications"`. Open the resulting bundle normally. See [launch options](CLI.md#launch-options) for menu-bar-only startup and optional login registration.

`./F1NCH/package-dmg.sh` rebuilds both architectures and writes a verified disk image under `F1NCH/build/`. The script does not publish to GitHub. The build uses the minimum deployment version in [Info.plist](Resources/Info.plist).

By default, the build uses an ad hoc signature and the hardened runtime. For a Developer ID build, set `STUDIO_GAUGE_SIGN_IDENTITY` to your Developer ID Application identity. Adding `STUDIO_GAUGE_NOTARY_PROFILE` selects an existing notarytool keychain profile and submits the image to Apple for notarization and stapling. [Apple’s distribution guide](https://developer.apple.com/macos/distribution/)

## Verification

Run `./F1NCH/Tests/run.sh` from the repository root for all 13 suites. See the [5.4 release checks](Validation-5.4.md) for test coverage and limitations. Previous reports cover [5.3](Validation-5.3.md), [5.2](Validation-5.2.md) and the [5.1 benchmark](Validation.md).

## References and notices

F1NCH is released under the [MIT License](../LICENSE). Both the app and the disk image include `LICENSE.txt` and `ThirdPartyNotices.txt`.

[Stats](https://github.com/exelban/stats) informed the menu bar options and the [interface data meter](https://github.com/exelban/stats/blob/a7891516ee79202e9d9fe22abf45061e6212ebb8/Modules/Net/readers.swift). F1NCH uses its own AppKit controls and keeps meter totals in memory. Its process view uses the system process utility when macOS restricts process counters, an approach also used by [macmon](https://github.com/vladkens/macmon).

The sensor mappings reference the [Stats sensor catalog](https://github.com/exelban/stats/blob/78482c84ba461677305cd3a57142a0c12b4e461d/Modules/Sensors/values.swift). The SMC reader references [swift-soc-metrics](https://github.com/GoodOlClint/swift-soc-metrics/tree/7454da9c72d420e602e54fa07aa23885de574961). Both MIT notices are included in [ThirdPartyNotices.txt](Resources/ThirdPartyNotices.txt).
