# F1NCH 5.4 checks

[User guide](README.md) · [Command line](CLI.md) · [Previous checks for 5.3](Validation-5.3.md)

Version 5.4 (build 14) targets macOS 13 or later. The Universal disk image contains Apple silicon and Intel code.

## Verify the download

For the [published 5.3 image](Validation-5.3.md#verify-the-download), use the 5.3 instructions. The commands below apply only to the 5.4 candidate. Save `F1NCH-5.4-universal.dmg` and its matching `SHA256SUMS.txt` in one folder. If you used Downloads, run these commands in Terminal.

```sh
cd "$HOME/Downloads" &&
shasum -a 256 -c SHA256SUMS.txt &&
hdiutil verify F1NCH-5.4-universal.dmg
```

Look for `F1NCH-5.4-universal.dmg: OK` and a successful image verification. Stop if either check fails. If you have different file names, check the version before continuing.

The disk image passed verification. The app copied from it passed strict signature verification for `arm64` and `x86_64`. This build uses an ad hoc signature and has no Apple notarization. A matching checksum only confirms the file matches the supplied digest.

## What was tested

| Area | Checks |
| --- | --- |
| Menu bar | CPU and GPU temperatures in all three display styles, unavailable values, gaps, width, saved selections and navigation to Sensors. |
| Sensors | Toggle a star by mouse or keyboard, filter favorites by group and search, restore saved keys and handle temporarily missing readings. |
| Interface meters | Compare received and sent bytes with local counters. Test separate interfaces, a stale first sample, clock changes, counter rollback, disappearing links, reset and clear. |
| App bundle | The packaged executable returned local sensor and network reports, help text and an empty speed history under isolated preferences. |
| Privacy | Test images use generated readings and example network addresses. The tests use simulated firewall changes and a local server for transfer measurements. |

The live checks used one Mac. Sensor availability varies. Signature verification of both architectures does not establish runtime behavior on every supported Mac. No firewall rule was changed on the host. No public internet speed measurement or full VoiceOver audit was performed.

The AppKit tour checked 42 layouts and verified visible content in all 571 recorded frames. It exercised both meter directions, reset and clear, the favorites filter, and all menu bar display styles.

## Reproduce the checks

Start at the repository root on a logged-in Mac with Apple’s Command Line Tools and Python 3. Run the [13 regression suites](Tests/run.sh) or pass specific suite names.

```sh
./F1NCH/Tests/run.sh
```

```sh
./F1NCH/Tests/run.sh Tray Inspection NetworkSnapshot
```

The [AppKit tour](Tests/Visual/run.sh) requires macOS 14.4 or later and screen recording access. Run it separately from tests that open other windows. Covering the test window can pause monitoring.

```sh
out="$(mktemp -d)"
./F1NCH/Tests/Visual/run.sh "$out/F1NCH-tour.mp4"
```

Before sharing output, review logs and captures for local paths, device details and network identifiers.
