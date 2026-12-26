# F1NCH 5.4 command line

[User guide](README.md) · [Data and privacy](README.md#sampling-and-storage) · [Build from source](../README.md#build)

Use the executable inside the app bundle. In Terminal, set the path for this shell session.

```sh
app="/Applications/F1NCH.app"
finch="$app/Contents/MacOS/F1NCH"
"$finch" --help
```

For a user-local install, set `app="$HOME/Applications/F1NCH.app"` instead. For a local build, start at the repository root and set `app="$PWD/F1NCH/build/F1NCH.app"`. Set `finch` again after changing `app`.

## Local reports

Use one report option per invocation. These commands do not start a speed test or send diagnostic probes. They print JSON to standard output, except for `--login-status` and `--help`, which print text.

| Option | Output | Before sharing |
| --- | --- | --- |
| `--sensors-json` | One snapshot with `sampledAt`, `readings`, `fans` and available power, temperature, thermal and battery summaries. | Omits volume names, process details and network addresses. Channel identifiers and readings can still reveal hardware characteristics. |
| `--network-json` | Route, DNS, interface status, counters, available Wi-Fi readings and global proxy modes. | May include a Wi-Fi name, IP addresses, gateways and DNS servers. Excludes the data meter and Incoming socket list. |
| `--speed-history` | Up to 150 saved results, newest first. A missing archive returns `[]`. | Can include timestamps, provider, endpoint and interface information. |
| `--sample` | Two observations ten seconds apart produce one system report. | Can include process names, PIDs, volume and interface names, and hardware data. |
| `--login-status` | Current macOS login-item state, such as `enabled`, `off` or `requires approval`. | The command leaves the registration unchanged. |
| `--help` | Common options and their purpose. | No system sample is taken. |

### List available temperature readings

The first command prints the complete sensor report. The second example uses Python 3 to show only temperature readings with known units.

```sh
"$finch" --sensors-json
```

```sh
"$finch" --sensors-json | python3 -c '
import json, sys
for row in json.load(sys.stdin)["readings"]:
    if row["unit"] == "°C" and not row.get("inferredUnit", False):
        print(row["id"], row["name"], row["value"], row["unit"])
'
```

Missing measurements may be absent from the JSON. Treat an absent field as unknown. An empty result from the filter means no matching channel was reported in that snapshot.

## Active network tests

Each of these commands initiates traffic. Run them individually when you want a measurement.

| Option | Destination and effect | Result fields |
| --- | --- | --- |
| `--check-gateway` | Sends four echo requests to a usable numeric gateway. Tries IPv4 first when choosing the target, then IPv6. | `received`, `transmitted`, `lossPercent`, `latencyMS`, `jitterMS`, `message` |
| `--trace-route` | Probes the IPv4 route to `1.1.1.1`, one probe per hop and up to twelve hops. | `reached`, `hops`, `message`. Hop addresses may identify the network. |
| `--speed-test` | Transfers generated data over HTTPS to Cloudflare and saves a successful measurement locally. A full run can transfer 242.1 MB of payload before overhead. | `downloadMbps`, `uploadMbps`, idle and loaded latency, jitter, byte counts, `finishedAt` and available endpoint details |

The speed test uses `speed.cloudflare.com` and `t0.speed.cloudflare.com` through `t2.speed.cloudflare.com`. Both the CLI and the dashboard use the same [local history](README.md#sampling-and-storage). See [measurement details](README.md#speed-test) for the difference between missing loaded latency and a measured zero.

### Handling failures in scripts

- Check the exit code **and** the result. Gateway and trace commands can return a valid JSON report with exit code 0 even when no replies arrived or the target was not reached.
- A speed test can print a measurement and then exit 1 if saving the result failed. Check standard error and the history before repeating a transfer.
- An unknown option or combining a report request with another report option exits with code 2. Run each option on its own.
- Firewall edits and Incoming monitoring are available in the [app](README.md#incoming-connections). There is no CLI option to block or quit an app.

## Launch options

Quit the running copy first. To launch only the menu bar monitor for this session, use `open "$app" --args --menu-bar-only`. This does not register a login item.

For automatic startup, use **Monitor → Start at Login** in the installed app. The optional launch argument `--enable-login` requests registration and can require approval in System Settings. A normal installation does not need this argument.

## Optional network helper

The [studio-gauge-network skill](Skills/studio-gauge-network/SKILL.md) wraps five commands. From its folder, run `scripts/network snapshot` for a passive report or `scripts/network history` for saved results. The `gateway`, `trace` and `speed` subcommands initiate the corresponding network tests.

The folder is in **Codex Skills** on the disk image and under `Contents/Resources/Skills` in the app. To use it in future Codex sessions, copy `studio-gauge-network` into `~/.codex/skills/`. If you used the older Fluxfinch helper, replace that helper with the current version. Set `F1NCH_APP` to the path of the desired `.app` bundle if it is outside the usual Applications folders.
