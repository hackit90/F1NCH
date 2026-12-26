# F1NCH 5.3 release checks

[Release and files](https://github.com/hackit90/F1NCH/releases/tag/v5.3) · [Source at v5.3](https://github.com/hackit90/F1NCH/tree/v5.3) · [User guide](README.md) · [Command line](CLI.md)

Version **5.3**, build **13**, targets macOS 13 and later. The [release commit](https://github.com/hackit90/F1NCH/commit/e89b4dae1ce0ed598ef67c0325a96b6c0238e779) contains the code used for this release. Documentation can change on `main` independently of the tagged app.

## Verify the download

Save [F1NCH-5.3-universal.dmg](https://github.com/hackit90/F1NCH/releases/download/v5.3/F1NCH-5.3-universal.dmg) and [SHA256SUMS.txt](https://github.com/hackit90/F1NCH/releases/download/v5.3/SHA256SUMS.txt) in the same folder. If you saved them to Downloads, run the following in Terminal.

```sh
cd "$HOME/Downloads" &&
shasum -a 256 -c SHA256SUMS.txt &&
hdiutil verify F1NCH-5.3-universal.dmg
```

Look for `F1NCH-5.3-universal.dmg: OK` followed by a successful disk image verification. Stop if either check fails. Check that the filenames and version match, then download both files again if needed.

| File | SHA-256 |
| --- | --- |
| `F1NCH-5.3-universal.dmg` | `52761b99ceb14eb47c8cdf1be8ac93e9369e27831f723582d00367134c6f35f4` |

The published DMG was downloaded without signing in. Its bytes matched the local release image, and the image passed verification. The app copied from the mounted image passed strict signature checks for both `arm64` and `x86_64`. The signature is ad hoc. A matching checksum confirms file integrity against this reference. It does not establish an Apple-verified publisher identity or notarization.

## What was tested

| Area | Evidence | Boundary |
| --- | --- | --- |
| Hardware and network | The packaged executable returned live sensor data and network interface counters. Separate checks covered JSON fields, flag conflicts and an empty isolated speed-test history. | Hardware availability varies. No personal sensor inventory or network snapshot is published. |
| Incoming TCP | Local IPv4, IPv6 and IPv4-mapped IPv6 connections exercised listener matching, process attribution, duplicate descriptors, disconnection and outbound filtering. | No remote host or public port was required. Direction remains an inference. |
| Firewall controls | AppKit tests covered opt-in monitoring, lifecycle, confirmation, a stale socket, undo and a simulated quit. A disposable command stub checked quoting, changed rules and a missing executable. | No live firewall changes, real administrator prompt or termination of another app. Enforcement against an external connection was not tested. |
| Network tests | Loopback HTTP transfers exercised latency, byte accounting, timeouts, cancellation and invalid responses. The transfer suite passed three times after the fixture timing was corrected. | No public internet speed result is claimed for 5.3. |
| Interface | The visual tour checked 42 layouts and decoded 2,394 frames. The separate Inspection suite checked 40 pinned layouts. Incoming was covered by its own AppKit test. | Visual fixtures used generated readings. This does not establish a full VoiceOver or physical-device matrix. |

The local checks did not cover every supported Mac or macOS version. A binary slice passing signature verification is separate from running the app on that processor. For historical measurements, see the [5.1 benchmark](Validation.md) and [5.2 checks](Validation-5.2.md).

## Reproduce the regression checks

Start in the repository root on a logged-in Mac with Apple’s Command Line Tools, a compatible Swift SDK and Python 3. The [runner](Tests/run.sh) builds the test executables in temporary storage. It reads real local system information where needed. The network fixtures use local loopback connections.

```sh
./F1NCH/Tests/run.sh
```

All 13 suites passed across local runs. You can also select suites by name.

```sh
./F1NCH/Tests/run.sh Sensors NetworkSnapshot
./F1NCH/Tests/run.sh Incoming Firewall Protection
```

| Suites | What they exercise |
| --- | --- |
| History, Cadence | Sampling, minute averages, storage recovery and demand-driven collection |
| Sensors, Tray | Available readings, inferred channels, ranges, search, live panel and compact layout |
| NetworkSnapshot, NetworkProbe | Interface fields, routes, link counters, loopback ping and cancellation |
| Incoming, Firewall, Protection | Local TCP sockets, rule checks and AppKit interaction with simulated actions |
| SpeedTest, SpeedHistory | Transfer phases, errors, saved results, deduplication and retention |
| Processes, Inspection | Filtering, stable process selection, linked charts, gaps and keyboard navigation |

## Record the UI tour

The [visual tour](Tests/Visual/run.sh) needs macOS 14.4 or later and a logged-in desktop session. It uses an isolated test app with fixture data, a private pasteboard and ScreenCaptureKit. Give it a new MP4 path.

```sh
out="$(mktemp -d)"
./F1NCH/Tests/Visual/run.sh "$out/F1NCH-tour.mp4"
```

Set `SG_QA_TOUR=speed` for the focused speed-test tour. Use `F1NCH_QA_IMAGES` with a new empty directory for stills. Check previews and embedded metadata before sharing captures or test logs.
