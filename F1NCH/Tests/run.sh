#!/bin/zsh
# Run all regression suites, or pass specific directory names such as History Tray.
set -eu
set -o pipefail
cd "${0:A:h:h}"
work=$(mktemp -d "${TMPDIR:-/tmp}/f1nch-tests.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/home"

sampling=(Sources/{Sampler,Telemetry,HardwareSensors}.swift)
dashboard=("$sampling[@]" Sources/{Tray,TrayPanel}.swift Sources/Dashboard*.swift
           Sources/Network*.swift Sources/{InternetSpeedTest,SpeedTestHistory}.swift)
if (( $# == 0 )); then
    set -- History Cadence Sensors NetworkSnapshot Incoming Firewall Protection NetworkProbe SpeedTest SpeedHistory Tray Processes Inspection
fi

for suite in "$@"; do
    case "$suite" in
        History) sources=("$sampling[@]" Sources/History.swift) ;;
        Cadence) sources=("$sampling[@]" Sources/{History,Engine}.swift) ;;
        Sensors) sources=("$sampling[@]") ;;
        NetworkSnapshot|NetworkProbe) sources=("Sources/$suite.swift") ;;
        Incoming|Firewall) sources=("Sources/Network$suite.swift") ;;
        SpeedTest) sources=(Sources/InternetSpeedTest.swift) ;;
        SpeedHistory) sources=(Sources/{InternetSpeedTest,SpeedTestHistory}.swift) ;;
        Tray|Processes|Inspection|Protection) sources=("$dashboard[@]") ;;
        *) print -u2 "Unknown suite: $suite"; exit 2 ;;
    esac
    print -r -- "Running $suite"
    binary="$work/check-$suite"
    xcrun swiftc -O -swift-version 5 "$sources[@]" "Tests/$suite/main.swift" -o "$binary"
    # Keep test defaults and files separate from the installed app.
    (
        export HOME="$work/home" CFFIXED_USER_HOME="$work/home" TMPDIR="$work/"
        if [[ "$suite" == SpeedTest ]]; then
            python3 Tests/SpeedTest/server.py "$binary"
        else
            "$binary"
        fi
    )
done
print -r -- "Regression suites passed: $#"
