#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
stage=$(mktemp -d)
app="$stage/AI Notch.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources" build
cp Preview/Info.plist "$app/Info.plist"
sdk="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk}"
if [[ ! -d "$sdk" && -z "${SDKROOT:-}" ]]; then sdk="$(xcrun --sdk macosx --show-sdk-path)"; fi
swiftc -sdk "$sdk" -module-cache-path "$PWD/build/modules" -D NOTCH_PREVIEW -target "$(uname -m)-apple-macos14" \
    boringNotch/AIActivityView.swift boringNotch/components/Notch/NotchVisibility.swift Preview/NotchPreview.swift -o "$app/MacOS/AINotch"
codesign --force --sign - "$stage/AI Notch.app"
ditto "$stage/AI Notch.app" "build/AI Notch.app"
codesign --verify --deep "build/AI Notch.app"
