#!/bin/zsh
# Package a Universal app and an Applications link in a read-only disk image.
set -eu
set -o pipefail
source_root="${0:A:h}"
out="${1:-$source_root/build}"
out="${out:A}"
mkdir -p "$out"
stage=$(mktemp -d "$out/.f1nch-dmg.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
payload="$stage/volume"
mkdir -p "$payload"
app="$payload/F1NCH.app"
identity="${STUDIO_GAUGE_SIGN_IDENTITY:--}"
profile="${STUDIO_GAUGE_NOTARY_PROFILE:-}"
if [[ -n "$profile" && "$identity" == "-" ]]; then
    print -u2 'A Developer ID Application signing identity is required for notarization.'
    exit 1
fi
"$source_root/build.sh" "$payload"
for arch in arm64 x86_64; do
    /usr/bin/lipo "$app/Contents/MacOS/F1NCH" -verify_arch "$arch"
done
/usr/bin/codesign --verify --strict --all-architectures "$app"
/bin/ln -s /Applications "$payload/Applications"
/usr/bin/ditto "$app/Contents/Resources/Skills" "$payload/Codex Skills"
/bin/cp "$source_root/Resources/Install.txt" "$payload/Install.txt"
/bin/cp "$app/Contents/Resources/LICENSE.txt" "$app/Contents/Resources/ThirdPartyNotices.txt" "$payload/"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")
image="$stage/F1NCH-$version-universal.dmg"
/usr/bin/hdiutil create -quiet -fs HFS+ -volname "F1NCH $version" -format UDZO -srcfolder "$payload" "$image"
if [[ "$identity" != "-" ]]; then
    /usr/bin/codesign --force --sign "$identity" --timestamp "$image"
fi
if [[ -n "$profile" ]]; then
    /usr/bin/xcrun notarytool submit "$image" --keychain-profile "$profile" --wait --output-format plist > "$stage/notary.plist"
    disposition=$(/usr/libexec/PlistBuddy -c 'Print status' "$stage/notary.plist")
    if [[ "$disposition" != "Accepted" ]]; then
        submission=$(/usr/libexec/PlistBuddy -c 'Print id' "$stage/notary.plist")
        print -u2 "Apple notarization returned $disposition (submission $submission)."
        exit 1
    fi
    /usr/bin/xcrun stapler staple "$image"
    /usr/bin/xcrun stapler validate "$image"
fi
/usr/bin/hdiutil verify -quiet "$image"
mv -f "$image" "$out/${image:t}"
print -r -- "$out/${image:t}"
