#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/integrated
out="$(mktemp -d "$PWD/build/integrated/tests.XXXXXX")"
sdk="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk}"
if [[ ! -d "$sdk" && -z "${SDKROOT:-}" ]]; then sdk="$(xcrun --sdk macosx --show-sdk-path)"; fi
compiler=(swiftc -sdk "$sdk" -parse-as-library -module-cache-path "$PWD/build/integrated/cache")
reader=(boringNotch/AIActivityView.swift boringNotch/ClaudeActivity.swift)
for suite in DesktopActivity ClaudeActivityTests AIActivityLayoutTests; do
    "${compiler[@]}" "${reader[@]}" boringNotch/components/Settings/{ConnectionsSettings,AIActivitySettings}.swift \
        "Integrated/Tests/$suite.swift" -o "$out/$suite"
    "$out/$suite"
done
"${compiler[@]}" BoringNotchXPCHelper/{ClaudeWindow,BoringNotchXPCHelper,BoringNotchXPCHelperProtocol}.swift \
    Integrated/Tests/ClaudeWindowTests.swift -o "$out/ClaudeWindowTests"
"$out/ClaudeWindowTests"
"${compiler[@]}" -typecheck -D NOTCH_PREVIEW boringNotch/AIActivityView.swift \
    boringNotch/components/Notch/NotchVisibility.swift Preview/NotchPreview.swift
echo "Standalone preview typecheck passed."
