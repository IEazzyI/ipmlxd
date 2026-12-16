#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UPSTREAM="$SWIFT_UPSTREAM"
DIST="$UPSTREAM/work/dist"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
OUT="$ROOT/swift-probe-dist"
APP="$OUT/Payload/SwiftLab.app"
rm -rf "$OUT"
mkdir -p "$APP/SwiftResources/clang/include"
LIB="$DIST/pkg-ios/libToolchainKit.a"
test -f "$LIB"
HEADER="$UPSTREAM/host/Toolchain/ToolchainShim.h"
test -f "$HEADER"
HEADERS="$(find "$UPSTREAM/work/build/ios/llvm/lib/clang" -type d -name include | head -1)"
test -f "$HEADERS/stddef.h"
cp -R "$HEADERS/." "$APP/SwiftResources/clang/include/"
xcrun --sdk iphoneos swiftc -swift-version 5 -target arm64-apple-ios17.0 \
  -sdk "$SDK" -parse-as-library -module-name SwiftLab \
  -import-objc-header "$HEADER" "$ROOT/SwiftExperiment/Probe.swift" \
  -L "$(dirname "$LIB")" -lToolchainKit -lc++ \
  -Xlinker -dead_strip -o "$APP/SwiftLab"
cp "$ROOT/SwiftExperiment/Info.plist" "$APP/"
cp "$UPSTREAM/LICENSE" "$APP/AGPL-LICENSE.txt"
cp "$UPSTREAM/work/src/swift/LICENSE.txt" "$APP/Swift-LICENSE.txt"
cp "$UPSTREAM/work/src/llvm-project/llvm/LICENSE.TXT" "$APP/LLVM-LICENSE.txt"
cp "$ROOT/SwiftExperiment/README.md" "$APP/SOURCE-NOTICE.txt"
xcrun lipo "$APP/SwiftLab" -verify_arch arm64
xcrun vtool -show-build "$APP/SwiftLab"
xcrun otool -L "$APP/SwiftLab"
if codesign -dv "$APP/SwiftLab" 2>/dev/null; then codesign --remove-signature "$APP/SwiftLab"; fi
(cd "$OUT" && zip -qr ipmlxd-swift-lab-unsigned.ipa Payload && unzip -t ipmlxd-swift-lab-unsigned.ipa)
