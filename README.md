# F1NCH for Mac

F1NCH is a free, open-source macOS menu bar monitor. Choose the readings you want to see, then click a peak in the dashboard to compare CPU, GPU, memory, disk and network activity at the same moment.

**[Download F1NCH 5.3 for Mac](https://github.com/hackit90/F1NCH/releases/download/v5.3/F1NCH-5.3-universal.dmg)** · [Verify the download](F1NCH/Validation-5.3.md#verify-the-download) · [User guide](F1NCH/README.md)

Requires macOS 13 or later on Apple silicon or Intel. The download is ad hoc signed and has no Apple notarization. [If macOS blocks the app](https://support.apple.com/102445)

<p>
  <a href="F1NCH/Previews/Menu-Bar.png"><img src="F1NCH/Previews/Menu-Bar.png" width="25%" alt="Menu bar panel with CPU load, memory pressure, free space, traffic, temperatures and power"></a>
  <a href="F1NCH/Previews/Peak-Moments.png"><img src="F1NCH/Previews/Peak-Moments.png" width="73%" alt="Dashboard comparing a pinned CPU peak with live disk and network readings"></a>
</p>

In this example, the dashboard shows disk reads of 4.5 MiB/s at the CPU peak. Both views use sample data.

## Quick start

1. Open the DMG, drag **F1NCH** into **Applications** and launch it. Quit any running copy before updating.
2. Right-click a reading and open **Menu Bar Readouts** to choose which graphs and values stay visible.
3. Click a reading to open the panel. Shift-click to jump to its dashboard page. F1NCH stays in the menu bar when you close the window.

The [5.4 source build](#build) adds CPU and GPU temperatures in the menu bar, sensor favorites and a data meter for each network interface.

## An open-source alternative to iStat Menus

If you use [iStat Menus](https://bjango.com/mac/istatmenus/) to track hardware and network activity, here’s how to do that in the current F1NCH source build.

| Task | How to do it in F1NCH |
| --- | --- |
| Investigate a slowdown | Pick a [CPU, disk or network peak](F1NCH/README.md#investigate-a-spike) from up to 24 hours of local history. Older points are one-minute averages. |
| Find a busy app | Sort [live processes](F1NCH/README.md#follow-a-process) by CPU or memory. Select a row to follow it as rankings change. |
| Track heat and power | Star your favorite [sensors](F1NCH/README.md#sensors) and reset all ranges before a workload. Available temperatures, fan speeds and power readings depend on your Mac. Fan speeds are read-only. |
| Measure data usage | Start a [data meter](F1NCH/README.md#measure-data-usage) on one interface to see bytes received and sent. Check Wi-Fi signal and packet errors separately. |
| Check incoming connections | Turn on [TCP monitoring](F1NCH/README.md#incoming-connections) to see listeners and likely inbound sessions. Optional macOS firewall rules apply to an entire app. Existing sessions can continue. |

[Chart history stays on your Mac](F1NCH/README.md#sampling-and-storage). Gateway checks, route traces and [speed tests](F1NCH/README.md#speed-test) send traffic on request. Review exported diagnostics before sharing them.

## Build

With Apple’s Command Line Tools installed, run these commands in Terminal.

```sh
git clone https://github.com/hackit90/F1NCH.git
cd F1NCH
./F1NCH/build.sh
open F1NCH/build/F1NCH.app
```

Run `./F1NCH/Tests/run.sh` from the same folder for the regression tests.

[Build and signing](F1NCH/README.md#build-and-run) · [Command line](F1NCH/CLI.md) · [Release checks](F1NCH/Validation-5.4.md) · [MIT license](LICENSE) · [Third-party notices](F1NCH/Resources/ThirdPartyNotices.txt)
