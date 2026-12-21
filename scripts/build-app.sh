#!/bin/bash
# Builds build/Left.app: the `left` CLI first (it ships inside the app), then the app via xcodegen + xcodebuild.
# UNIVERSAL=1 builds arm64 + x86_64; the default is this Mac's architecture only.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

if [[ "${UNIVERSAL:-0}" == 1 ]]; then
  arch_flags=(--arch arm64 --arch x86_64)
  arch_settings=(ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO)
  destination='generic/platform=macOS'
else
  arch_flags=()
  arch_settings=()
  destination='platform=macOS,arch=arm64'
fi
swift build -c release --product left ${arch_flags[@]+"${arch_flags[@]}"}
mkdir -p App/Resources
cp "$(swift build -c release --product left ${arch_flags[@]+"${arch_flags[@]}"} --show-bin-path)/left" App/Resources/left

version="$(sed -n 's/^public let leftVersion = "\(.*\)"$/\1/p' Sources/LeftCore/Version.swift)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "no version in Sources/LeftCore/Version.swift" >&2; exit 1; }
# Sparkle compares build numbers, so every commit on main gets a larger one.
build_number="$(git rev-list --count HEAD)"

(cd App && xcodegen generate --quiet)
mkdir -p build
if ! xcodebuild -project App/Left.xcodeproj -scheme Left -configuration Release \
  -derivedDataPath build/DerivedData -destination "$destination" \
  MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build_number" \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES ${arch_settings[@]+"${arch_settings[@]}"} build >build/xcodebuild.log 2>&1; then
  grep -E "error:" build/xcodebuild.log | sort -u | cut -c1-300 | head -30
  echo "xcodebuild failed; full log: build/xcodebuild.log" >&2
  exit 1
fi

rm -rf build/Left.app
cp -R build/DerivedData/Build/Products/Release/Left.app build/Left.app
echo "built $root/build/Left.app"
