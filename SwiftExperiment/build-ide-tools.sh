#!/usr/bin/env bash
# Only for the matching full native compiler build.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UPSTREAM="${SWIFT_UPSTREAM:?}"
OUT="$ROOT/unified-dist"
APP="$OUT/Payload/ipmlxd.app"
BUILD="$UPSTREAM/work/build/ios/swift"
SRC="$UPSTREAM/work/src/swift"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
test -f "$APP/ipmlxd"
cmake -S "$SRC" -B "$BUILD" -DSWIFT_BUILD_SOURCEKIT=ON -DSWIFT_SOURCEKIT_USE_INPROC_LIBRARY=ON -DHAVE_XPC_H=OFF
ninja -C "$BUILD" -j"${JOBS_N:-3}" sourcekitdInProc
SK="$(find "$BUILD" -type f \( -name 'libsourcekitdInProc.dylib' -o -name 'sourcekitdInProc' \) | head -n 1)"
test -n "$SK"
cd "$ROOT/SwiftExperiment/Formatter"
xcrun swift package resolve
xcrun swift build -c release --triple arm64-apple-ios17.0 --sdk "$SDK" --product IPMLXDFormatter -j "${JOBS_N:-3}"
BIN="$(xcrun swift build -c release --triple arm64-apple-ios17.0 --sdk "$SDK" --show-bin-path)"
test -f "$BIN/libIPMLXDFormatter.dylib"
cd "$ROOT"
wrap_framework() {
  local binary="$1" name="$2" symbol="$3"
  local fw="$APP/Frameworks/$name.framework"
  mkdir -p "$fw"
  cp "$binary" "$fw/$name"
  xcrun install_name_tool -id "@rpath/$name.framework/$name" "$fw/$name"
  xcrun lipo "$fw/$name" -verify_arch arm64
  xcrun nm -gjU "$fw/$name" > "$OUT/$name.exports"
  grep -qx "$symbol" "$OUT/$name.exports"
  xcrun vtool -show-build "$fw/$name"
  xcrun otool -L "$fw/$name" | tail -n +2 | awk '{print $1}' | while read -r dep; do
    case "$dep" in
      /usr/lib/*|/System/Library/Frameworks/*) ;;
      "@rpath/$name.framework/$name") ;;
      @rpath/libswift*.dylib) ;;
      @rpath/*) test -f "$APP/Frameworks/${dep#@rpath/}" ;;
      *) echo "Unsupported dependency: $dep" >&2; exit 1 ;;
    esac
  done
  python3 - "$fw/Info.plist" "$name" <<'PY'
import plistlib,sys
p,n=sys.argv[1:]
with open(p,'wb') as f: plistlib.dump(dict(CFBundleIdentifier='com.ipmlxd.lab.'+n.lower(),CFBundleName=n,CFBundleExecutable=n,CFBundlePackageType='FMWK',CFBundleVersion='1',CFBundleShortVersionString='1.0',MinimumOSVersion='17.0',CFBundleSupportedPlatforms=['iPhoneOS']),f)
PY
  if codesign -dv "$fw/$name" 2>/dev/null; then codesign --remove-signature "$fw/$name"; fi
}
wrap_framework "$SK" IPMLXDSourceKit _sourcekitd_initialize
wrap_framework "$BIN/libIPMLXDFormatter.dylib" IPMLXDFormatter _ipmlxd_swift_format
cp SwiftExperiment/Formatter/Package.resolved "$APP/SwiftFormat-Package.resolved"
mkdir -p "$APP/SwiftFormatLicenses"
for dir in SwiftExperiment/Formatter/.build/checkouts/*; do
  for license in "$dir"/LICENSE*; do
    test -f "$license" || continue
    cp "$license" "$APP/SwiftFormatLicenses/$(basename "$dir")-$(basename "$license")"
  done
done
rm -f "$OUT/ipmlxd-unified-unsigned.ipa"
(cd "$OUT" && zip -qr ipmlxd-unified-unsigned.ipa Payload && unzip -tq ipmlxd-unified-unsigned.ipa)
