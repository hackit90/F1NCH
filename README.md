# F1NCH

**A native menu bar system monitor for macOS 13 and later.** F1NCH tracks CPU, GPU, memory, disk, network and hardware sensors. Click the menu bar readings for a live panel, or open the dashboard to inspect history and compare speed tests.

[Get F1NCH 5.1](https://github.com/hackit90/F1NCH/releases/tag/v5.1) · [Build from source](#build) · [App guide](F1NCH/README.md) · [MIT License](LICENSE)

**New in the 5.3 source build** · Search hardware readings by key or unit and compare their observed minimum and maximum. Network now shows address prefixes, queue drops, multicast traffic and Wi-Fi transmit power where available. Open [Incoming](F1NCH/README.md#incoming-connections) with **⇧⌘I** to monitor visible TCP listeners and likely inbound connections. Blocking new connections to a chosen app requires confirmation and administrator approval.

**History and processes** · Pin a spike to compare the readings at that moment with the latest sample. Follow it from Overview into Compute, I/O, Network traffic or Sensors. **Copy** puts the readings, changes and UTC timestamps on the clipboard as a table.

In **Processes**, search for an app to see the combined CPU and resident memory of matching processes. Select a process to follow it as rankings change. [See the process view](F1NCH/Previews/Processes.png) · [See a compact comparison](F1NCH/Previews/Comparison-Compact.png)

![F1NCH dashboard inspecting three charts at the same time, using demonstration data](F1NCH/Previews/Peak-Moments.png)

[Dark appearance](F1NCH/Previews/Overview-Dark.png) · [Light appearance](F1NCH/Previews/Overview-Light.png) · [Menu bar panel](F1NCH/Previews/Menu-Bar.png) · [Compact diagnostics](F1NCH/Previews/Diagnostics-Compact.png) · [Speed test](F1NCH/Previews/Speed-Test.png)

All previews use generated readings. The [app guide](F1NCH/README.md) covers controls, the network helper, data storage and tests.

## Install

Download the Universal DMG from the [5.1 release](https://github.com/hackit90/F1NCH/releases/tag/v5.1), open it and drag F1NCH into Applications. Quit an older copy before replacing it. The disk image includes Apple silicon and Intel builds.

The app is ad-hoc signed and has no Apple notarization. macOS may prevent a downloaded copy from opening. You can [build locally](#build) or review [Apple’s first-open guidance](https://support.apple.com/102445).

Monitoring and history storage run locally. The optional gateway check, route trace and Cloudflare speed test send traffic when you start them. A speed test can transfer up to 250 MB.

## Performance

With all six menu bar graphs and values visible at ten-second intervals, F1NCH 5.1 used 26% less CPU time and 27% less physical memory than 5.0 in the benchmark. The CPU energy attributed to F1NCH fell 55%. These results average two 175-second runs per build.

[Download the interactive comparison](https://github.com/hackit90/F1NCH/releases/download/v5.1/F1NCH-5.1-Performance.html) · [Read the results and limitations](F1NCH/Validation.md) · [Reproduce the measurements](F1NCH/Tests/Performance/README.md)

Open the downloaded HTML file in a browser. It contains the charts and measurements and works offline. The comparison covers 5.0 and 5.1. [See the 5.2 validation notes](F1NCH/Validation-5.2.md) for the earlier history and process changes.

## Build

Install Apple’s Command Line Tools, then run the following commands in Terminal.

```sh
git clone https://github.com/hackit90/F1NCH.git
cd F1NCH/F1NCH
./build.sh
open build/F1NCH.app
```

Run `./F1NCH/Tests/run.sh` to check the build on a Mac. The [app guide](F1NCH/README.md#verification) also covers the recorded UI tour.

To build a Universal disk image in the repository folder, run `./F1NCH/package-dmg.sh .` from the repository root. Both builds default to ad-hoc signing. The deployment target is macOS 13 or later.

## Upgrading from Fluxfinch

Quit the older app before opening F1NCH. The bundle identifier and local data locations remain the same. If you have installed the optional network helper, update it from the new disk image. The [release checks](F1NCH/Validation.md) document the tested upgrade.

## License

F1NCH is available under the [MIT License](LICENSE). You can use, copy, modify, distribute and sell copies, including modified versions. Keep the copyright and permission notices with copies or substantial portions of the software. The [third-party notices](F1NCH/Resources/ThirdPartyNotices.txt) credit Stats and swift-soc-metrics.
