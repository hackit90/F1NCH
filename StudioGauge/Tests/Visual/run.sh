#!/bin/zsh
# Run on macOS 14.4+ in a logged-in desktop session.
# Set SG_QA_TOUR=speed for the focused live speed and persistent history recording.
set -eu
set -o pipefail
root="${0:A:h:h:h}"
(( $# == 1 )) || { print -u2 'Supply a new output .mp4 path.'; exit 2; }
output="${1:A}"
[[ -n "$output" && "$output" == *.mp4 && ! -e "$output" ]] || { print -u2 'Supply a new output .mp4 path.'; exit 2; }
work=$(mktemp -d "${TMPDIR:-/tmp}/fluxfinch-ui.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
fixture="$work/Fluxfinch Visual Test.app"
mkdir -p "$fixture/Contents/MacOS" "$fixture/Contents/Resources"
cp "$root/Resources/FluxfinchMark.png" "$fixture/Contents/Resources/"
(
    cd "$root"
    xcrun swift Tools/render-icon.swift "$work/Fluxfinch.iconset"
)
iconutil -c icns "$work/Fluxfinch.iconset" -o "$fixture/Contents/Resources/Fluxfinch.icns"
id="local.fluxfinch.visualtest.$(/usr/bin/uuidgen)"
# Use the shipping name, version, language inventory and icon declaration.
# Only the executable and preferences domain belong to the isolated test.
cp "$root/Resources/Info.plist" "$fixture/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $id" "$fixture/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable VisualTest' "$fixture/Contents/Info.plist"
src=( "$root"/Sources/*.swift )
src=( ${src:#*/main.swift} )
mkdir -p "$work/Sources" "$work/Visual"
cp "$src[@]" "$work/Sources/"
cp "$root"/Tests/Visual/*.swift "$work/Visual/"
xcrun swiftc -parse-as-library -whole-module-optimization -O -swift-version 5 -target "$(uname -m)-apple-macos14.4" "$work"/Sources/*.swift "$work"/Visual/*.swift -o "$fixture/Contents/MacOS/VisualTest"
"$fixture/Contents/MacOS/VisualTest" "$work/recording.mp4"
xcrun swiftc -O -parse-as-library -target "$(uname -m)-apple-macos14.4" "$root/Tests/Visual/Verify/main.swift" -o "$work/verify-recording"
"$work/verify-recording" "$work/recording.mp4"
mv "$work/recording.mp4" "$output"
