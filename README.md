# F1NCH

F1NCH 5.1 monitors CPU, GPU, memory, disk, network and hardware sensors on macOS. Click the menu bar readings for a live panel, or open the dashboard to inspect history and compare speed tests.

Use **Peak Moments** to jump to a spike and compare all the graphs at once. Click a legend label to isolate a line. The menu bar panel has its own time range, and **Options → Sample Interval** includes a 30-second low-power mode.

![F1NCH dashboard inspecting three charts at the same time, using demonstration data](F1NCH/Previews/Peak-Moments.png)

[Dark appearance](F1NCH/Previews/Overview-Dark.png) · [Light appearance](F1NCH/Previews/Overview-Light.png) · [Menu bar panel](F1NCH/Previews/Menu-Bar.png) · [Compact diagnostics](F1NCH/Previews/Diagnostics-Compact.png) · [Speed test](F1NCH/Previews/Speed-Test.png)

All previews use generated readings. The [app guide](F1NCH/README.md) covers controls, the network helper, data storage and tests.

## Performance

With all six menu bar graphs and values visible at ten-second intervals, F1NCH 5.1 used 26% less CPU time and 27% less physical memory than 5.0 on the test Mac Studio. The CPU energy attributed to F1NCH fell 55%. These results average two 175-second runs per build.

[Open the interactive comparison](F1NCH-5.1-Performance.html) · [Read the results and limitations](F1NCH/Validation.md) · [Reproduce the measurements](F1NCH/Tests/Performance/README.md)

## Build

Run these commands in the repository with Apple’s Command Line Tools installed.

```sh
cd F1NCH
./build.sh
open build/F1NCH.app
```

To build a Universal disk image in the repository folder, run `./F1NCH/package-dmg.sh .` from the repository root. Both builds default to ad-hoc signing. The deployment target is macOS 13 or later.

## Upgrading from Fluxfinch

Quit the older app before opening F1NCH. The bundle identifier and local data locations remain the same. If you have installed the optional network helper, update it from the new disk image. The [release checks](F1NCH/Validation.md) document the tested upgrade.
