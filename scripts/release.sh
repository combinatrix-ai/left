#!/bin/bash
# Builds the files of one release into dist/<tag>/: Left.app (universal, Developer ID, notarized, stapled),
# the DMG people download, the ZIP Sparkle installs, appcast.xml and checksums. It publishes nothing.
#
#   NOTARY_PROFILE   notarytool keychain profile (default left-notary)
#   ED_KEY_FILE      Sparkle private key file; without it the key comes from the login keychain (account "left")
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

version="$(sed -n 's/^public let leftVersion = "\(.*\)"$/\1/p' Sources/LeftCore/Version.swift)"
tag="${TAG:-v$version}"
identity="${CODESIGN_IDENTITY:-Developer ID Application: COMBINATRIX K.K. (3Y275A5TZ8)}"
notary_profile="${NOTARY_PROFILE:-left-notary}"
out="${OUTPUT_DIR:-$root/dist/$tag}"
app="$out/Left.app"
# No version in the name, so the site can link to releases/latest/download/Left.dmg for good.
dmg="$out/Left.dmg"
zip="$out/Left-$tag.zip"

[[ "$tag" == "v$version" ]] || { echo "tag $tag does not match version $version" >&2; exit 1; }
[[ ! -e "$out" ]] || { echo "refusing to overwrite $out" >&2; exit 1; }

UNIVERSAL=1 scripts/build-app.sh
mkdir -p "$out"
cp -R build/Left.app "$app"

# Notarization wants every executable signed with the hardened runtime and a timestamp, innermost first.
sign() { codesign --force --options runtime --timestamp --sign "$identity" "$@"; }
sparkle="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
sign "$sparkle/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$sparkle/XPCServices/Downloader.xpc"
sign "$sparkle/Autoupdate"
sign "$sparkle/Updater.app"
sign "$app/Contents/Frameworks/Sparkle.framework"
sign "$app/Contents/Resources/left"
sign "$app"
codesign --verify --deep --strict "$app"
for binary in "$app/Contents/MacOS/Left" "$app/Contents/Resources/left"; do
  [[ "$(lipo -archs "$binary")" == "x86_64 arm64" ]] || { echo "$binary is not universal" >&2; exit 1; }
done

ditto -c -k --keepParent "$app" "$zip"
xcrun notarytool submit "$zip" --keychain-profile "$notary_profile" --wait
xcrun stapler staple "$app"
# The ZIP Sparkle downloads must hold the stapled app, so it is made again and only then signed.
rm "$zip"
ditto -c -k --keepParent "$app" "$zip"

sign_update="build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update"
if [[ -n "${ED_KEY_FILE:-}" ]]; then
  enclosure="$("$sign_update" "$zip" --ed-key-file "$ED_KEY_FILE")"
else
  enclosure="$("$sign_update" "$zip" --account left)"
fi
plist="$app/Contents/Info.plist"
cat >"$out/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Left</title>
    <link>https://left.combinatrix.ai/</link>
    <description>Most recent updates to Left.</description>
    <language>en</language>
    <item>
      <title>Version $version</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$plist")</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/combinatrix-ai/left/releases/download/$tag/Left-$tag.zip" $enclosure type="application/octet-stream" />
    </item>
  </channel>
</rss>
XML

staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
cp -R "$app" "$staging/"
ln -s /Applications "$staging/Applications"
hdiutil create -volname Left -srcfolder "$staging" -ov -format UDZO "$dmg" >/dev/null
codesign --sign "$identity" --timestamp "$dmg"
xcrun notarytool submit "$dmg" --keychain-profile "$notary_profile" --wait
xcrun stapler staple "$dmg"

xcrun stapler validate "$app"
xcrun stapler validate "$dmg"
spctl --assess --type execute --verbose=2 "$app"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"

(cd "$out" && shasum -a 256 Left.dmg "Left-$tag.zip" appcast.xml >"Left-$tag-checksums.txt")
echo "release files in $out"
