#!/bin/zsh
# Build a Universal 2 app with Apple's Command Line Tools. Set STUDIO_GAUGE_SIGN_IDENTITY
# to a Developer ID Application identity to sign with a secure timestamp.
set -eu
set -o pipefail
source_root="${0:A:h}"
dest="${1:-$source_root/build}"
dest="${dest:A}"
mkdir -p "$dest"
cd "$source_root"
stage=$(mktemp -d "$dest/.f1nch.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/F1NCH.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/F1NCHMark.png Resources/ThirdPartyNotices.txt "$app/Contents/Resources/"
cp "$source_root/../LICENSE" "$app/Contents/Resources/LICENSE.txt"
/usr/bin/ditto Skills "$app/Contents/Resources/Skills"

min_os=$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' "$app/Contents/Info.plist")
bundle_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist")
sdk=$(/usr/bin/xcrun --sdk "${SDKROOT:-macosx}" --show-sdk-path)
executable="$app/Contents/MacOS/F1NCH"
slices=()
for arch in arm64 x86_64; do
    slice="$stage/F1NCH-$arch"
    /usr/bin/xcrun swiftc -O -whole-module-optimization -swift-version 5 -sdk "$sdk" -target "${arch}-apple-macos${min_os}" Sources/*.swift -o "$slice"
    slices+=("$slice")
done
/usr/bin/xcrun lipo -create "${slices[@]}" -output "$executable"
/usr/bin/xcrun lipo "$executable" -verify_arch arm64
/usr/bin/xcrun lipo "$executable" -verify_arch x86_64
/usr/bin/xcrun swift Tools/render-icon.swift "$stage/F1NCH.iconset"
/usr/bin/iconutil -c icns "$stage/F1NCH.iconset" -o "$app/Contents/Resources/F1NCH.icns"

identity="${STUDIO_GAUGE_SIGN_IDENTITY:--}"
sign_options=(--force --options runtime --identifier "$bundle_id")
if [[ "$identity" != "-" ]]; then sign_options+=(--timestamp); fi
/usr/bin/codesign "${sign_options[@]}" --sign "$identity" "$app"
/usr/bin/codesign --verify --strict --all-architectures "$app"

# Stage and destination share a filesystem. The old complete bundle stays at the
# target until the new verified bundle is ready to replace it in one rename.
target="$dest/F1NCH.app"
/usr/bin/xcrun swift - "$app" "$target" "$bundle_id" <<'SWIFT'
import Darwin
import Foundation

let source = CommandLine.arguments[1]
let target = CommandLine.arguments[2]
let expectedID = CommandLine.arguments[3]
if renamex_np(source, target, UInt32(RENAME_EXCL)) != 0 {
    guard errno == EEXIST else { perror("Publish app"); exit(1) }
    var info = stat()
    guard lstat(target, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
          let plist = NSDictionary(contentsOfFile: target + "/Contents/Info.plist"),
          plist["CFBundleIdentifier"] as? String == expectedID else {
        fputs("Destination contains a different app or is not an app directory.\n", stderr)
        exit(1)
    }
    guard renamex_np(source, target, UInt32(RENAME_SWAP)) == 0 else {
        perror("Atomically replace app")
        exit(1)
    }
}
SWIFT
print -r -- "$target"
