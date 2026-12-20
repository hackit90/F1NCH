# F1NCH 5.0 release checks

Tested build 10 on 20 December 2026 on a Mac Studio with Apple M4 Max and macOS 27.2.1.

## Installed upgrade

The disk image passed verification. Its read-only volume contained the Universal app, an Applications link, installation instructions and the optional network helper. A copy of the mounted app matched the source bundle on disk. The F1NCH mark is byte-identical to the Fluxfinch 4.1 bird.

The local installation replaced Fluxfinch 4.1. The dashboard and menu bar opened from `~/Applications/F1NCH.app`. After a restart, the live app showed CPU, GPU, memory and network readings. The previous 1120 × 724 dashboard frame was restored after the first launch opened at compact size. A second launch retained its size and position.

| Check | Result |
| --- | --- |
| Menu bar and sampling | All six readouts retained, with 10-second sampling |
| Start at Login | Enabled before the upgrade and after the restart. A full logout and login was not performed. |
| System history | SQLite integrity check passed. The rolling archive retained 1,440 common minutes across the update. |
| Network history | The archive remained byte-identical. Both saved tests appeared via the installed app and updated helper. |
| Live telemetry | The packaged executable returned 39 sensor readings and two fan speeds. |
| Shortcut | Show Speed Test opened saved results and left the start action ready. No external bandwidth test ran. |

## UI coverage

The native test app used generated readings and a private test clipboard. Its recorder used ScreenCaptureKit for app windows and AppKit for the system-hosted status item. Both H.264 movies are 1440 × 960. Decoding every frame confirmed visible app content. The preview images in this repository come from these runs.

| Recording in the local project folder | Scenes | Decoded frames | Duration |
| --- | ---: | ---: | ---: |
| F1NCH-5.0-UI-Test.mp4 | 86 | 1,058 | 110.37 s |
| F1NCH-5.0-Speed-Test.mp4 | 31 | 504 | 52.12 s |

All six dashboard pages passed bounds, width and overlap checks at 570 × 430, 760 × 515, 910 × 600, 1039 × 680, 1040 × 680, 1060 × 692 and 1280 × 800. The tests also covered compact network subpages and the menu bar panel.

The palette test checked the specified text and data colors against their card, chart, sidebar and reference menu backgrounds at a minimum contrast ratio of 4.5 to 1 in light, dark and both increased-contrast appearances. Actual translucent menu backgrounds depend on the desktop. The tests also exercised pinning samples, keyboard navigation, filtering, sorting, speed history, clipboard output, cancellation, offline states and reopening the app.

All eight command-line suites passed. They cover history storage, sample cadence, tray layouts, network snapshots, probes, loopback speed measurements, concurrent history writers and hardware sensors. Reproduction commands are in the [app guide](README.md#verification).

## Distribution limits

The DMG contains arm64 and x86_64 code. Both slices declare macOS 13.0 and passed strict signature verification. The linker warned that the local Swift compatibility archive for parameter packs lacks an x86_64 slice. Intel linking completed, and the binary inspection found no unresolved pack symbols. Intel execution was unavailable on this Mac. The oldest supported OS and physical MacBook battery hardware were not tested.

The local signature uses the hardened runtime. There was no Developer ID signing identity, and the build has no Apple notarization.

The local release file is `F1NCH-5.0-universal.dmg`. Its SHA-256 digest is `83ea4a45bd1d47faaae63d572f4aa15934875700e11a2f83d9bd7f1cafedd4b7`.
