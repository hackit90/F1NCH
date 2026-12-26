# F1NCH

A native macOS menu bar monitor for CPU, GPU, memory, storage, sensors and network activity. Pin a spike, follow the busiest process or check which apps are listening for connections.

**[Download F1NCH 5.3 for Mac](https://github.com/hackit90/F1NCH/releases/download/v5.3/F1NCH-5.3-universal.dmg)** · [Release notes and checksum](https://github.com/hackit90/F1NCH/releases/tag/v5.3) · [User guide](F1NCH/README.md) · [Deutsch](README.de.md)

macOS 13 or later · Apple silicon and Intel · Ad hoc signed, without Apple notarization

![F1NCH dashboard comparing a pinned CPU peak with live readings across CPU, disk and network charts](F1NCH/Previews/Peak-Moments.png)

[Light appearance](F1NCH/Previews/Overview-Light.png) · [Dark appearance](F1NCH/Previews/Overview-Dark.png) · [Menu bar panel](F1NCH/Previews/Menu-Bar.png) · [Compact comparison](F1NCH/Previews/Comparison-Compact.png)

## Install

1. Download the Universal DMG above. No GitHub account is needed. To [verify the download](F1NCH/Validation-5.3.md#verify-the-download), save `SHA256SUMS.txt` from the same release beside it.
2. Quit any running copy of F1NCH, Fluxfinch or Studio Gauge. Open the disk image and drag **F1NCH** into **Applications**. Use the same Applications folder when upgrading.
3. Open F1NCH from Applications. If macOS blocks the downloaded app, review [Apple’s guidance](https://support.apple.com/102445) or [build from source](#build).

Click a menu bar reading to see the live panel. Shift-click it to jump to its dashboard page. Closing the window leaves monitoring in the menu bar. **Start at Login** is optional.

## Find what changed

| Question | Where to look |
| --- | --- |
| What happened when the Mac slowed down? | [Overview → Peaks](F1NCH/README.md#investigate-a-spike) compares a point in the last 24 hours with live readings. |
| Which process is using CPU or memory? | [Processes](F1NCH/README.md#follow-a-process) **⌘5** tracks a selected row as rankings change. |
| How hot did a sensor get? | [Sensors](F1NCH/README.md#sensors) **⌘4** shows current, minimum and maximum readings. Search by name, key or unit. |
| Is the problem on the local link? | [Network](F1NCH/README.md#network-diagnostics) **⌘6** shows interface errors, queue drops, Wi-Fi readings and gateway tests. |
| Does latency rise during an upload? | [Speed Test](F1NCH/README.md#speed-test) **⇧⌘T** compares idle and loaded latency and saves completed results. |
| Which app opened a port? | [Incoming](F1NCH/README.md#incoming-connections) **⇧⌘I** shows visible TCP listeners and likely incoming sessions when you turn on **Monitor**. |

## New in 5.3

The sensor inventory discovers more read-only channels and marks inferred units. Network details include address prefixes, interface flags, multicast counts and Wi-Fi transmit power where available.

![Incoming view with a new simulated connection, its local and remote addresses, and the selected app’s controls](F1NCH/Previews/Incoming.png)

**Incoming** starts with socket monitoring off. It infers direction from a matching listener. You can [block new connections to a supported app](F1NCH/README.md#block-an-app) after confirmation and administrator authorization. The rule covers the whole app. Existing sessions may continue.

All previews use demonstration data. [Sensor inventory](F1NCH/Previews/Sensors.png) · [Interface counters](F1NCH/Previews/Connection.png) · [Speed test](F1NCH/Previews/Speed-Test.png)

## Data and permissions

History stays on your Mac. The Incoming list clears when the view is hidden. Firewall rules persist in macOS until changed. Gateway checks, route traces and speed tests send traffic only when started. A full speed test can transfer about 242 MB of payload.

[What is stored and shared](F1NCH/README.md#sampling-and-storage) · [Command-line reports](F1NCH/CLI.md) · [5.3 test coverage and limits](F1NCH/Validation-5.3.md)

## Build

Install Apple’s Command Line Tools. Run these commands in Terminal to build the tagged release.

```sh
git clone --branch v5.3 https://github.com/hackit90/F1NCH.git
cd F1NCH
./F1NCH/build.sh
open F1NCH/build/F1NCH.app
```

From the same directory, run `./F1NCH/Tests/run.sh` for the regression suites or `./F1NCH/package-dmg.sh` to build a local disk image. Omit `--branch v5.3` to work on the latest source. [Build and signing options](F1NCH/README.md#build-and-run)

## Upgrading from Fluxfinch

The bundle identifier and local history paths are unchanged. Check your history before removing the old app. If you use the optional network helper, [update it from the new disk image](F1NCH/CLI.md#optional-network-helper).

## Performance

The [5.0 and 5.1 comparison](F1NCH/Validation.md) covers earlier builds. It does not establish performance for 5.3. [Download the interactive report](https://github.com/hackit90/F1NCH/releases/download/v5.1/F1NCH-5.1-Performance.html) to open it offline, or [reproduce the measurements](F1NCH/Tests/Performance/README.md).

## License

[MIT](LICENSE). Keep the copyright and permission notices with copies or substantial portions of the software. [Third-party notices](F1NCH/Resources/ThirdPartyNotices.txt) credit Stats and swift-soc-metrics.
