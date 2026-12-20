# F1NCH

F1NCH 5.0 monitors CPU, GPU, memory, disk, network and hardware sensors on macOS. Click the menu bar readings for a live panel, or open the dashboard to inspect history and compare speed tests.

![F1NCH dashboard in dark mode, using demonstration data](F1NCH/Previews/Overview-Dark.png)

[Light appearance](F1NCH/Previews/Overview-Light.png) · [Menu bar panel](F1NCH/Previews/Menu-Bar.png) · [Compact diagnostics](F1NCH/Previews/Diagnostics-Compact.png) · [Speed test](F1NCH/Previews/Speed-Test.png)

All previews use generated readings. The [app guide](F1NCH/README.md) covers controls, the network helper, data storage and tests.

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
