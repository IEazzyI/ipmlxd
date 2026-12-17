#!/usr/bin/env bash
# Assemble a compiler framework into the existing ipmlxd IPA.
set -euxo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UPSTREAM="$SWIFT_UPSTREAM"
BASE="$1"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
BUILD="$UPSTREAM/work/build/ios"
SRC="$UPSTREAM/work/src"
OUT="$ROOT/unified-dist"
rm -rf "$OUT"
mkdir -p "$OUT"
unzip -q "$BASE" -d "$OUT"
APP="$OUT/Payload/ipmlxd.app"
test -f "$APP/ipmlxd"
FW="$APP/Frameworks/IPMLXDSwiftCompiler.framework"
mkdir -p "$FW" "$APP/SwiftResources/clang/include" "$OUT/module-build"
TMP="$OUT/module-build"
HEADERS="$(find "$BUILD/llvm/lib/clang" -type d -name include | head -1)"
test -f "$HEADERS/stddef.h"
cp -R "$HEADERS/." "$APP/SwiftResources/clang/include/"
xcrun clang++ -c -O2 -std=c++17 -fno-rtti -fno-exceptions -DNDEBUG -fvisibility=hidden \
  -target arm64-apple-ios17.0 -isysroot "$SDK" \
  -I "$SRC/swift/include" -I "$BUILD/swift/include" \
  -I "$SRC/llvm-project/llvm/include" -I "$BUILD/llvm/include" \
  -I "$SRC/llvm-project/clang/include" -I "$BUILD/llvm/tools/clang/include" \
  "$ROOT/SwiftExperiment/CompilerModule.cpp" -o "$TMP/CompilerModule.o"
# Use the compiler's own link closure, not the older LLVM archives in ipmlxd.
ninja -C "$BUILD/swift" -t commands swift-frontend | tail -1 > "$TMP/frontend-link.txt"
python3 - "$BUILD/swift" "$TMP/frontend-link.txt" "$TMP/archives.txt" <<'PY'
import sys, pathlib, shlex
base=pathlib.Path(sys.argv[1])
parts=shlex.split(pathlib.Path(sys.argv[2]).read_text())
paths=[]
for item in parts:
    if not item.endswith(('.a','.o')): continue
    p=(base/item).resolve()
    if not p.is_file(): continue
    if p.name in ('driver.o','driver.cpp.o','swift-frontend.cpp.o','swift-frontend.o'): continue
    if p not in paths: paths.append(p)
assert len(paths)>20, 'Unexpected frontend link layout'
pathlib.Path(sys.argv[3]).write_text('\n'.join(map(str,paths))+'\n')
PY
# Merge the static archive closure for Swift, with our own narrow C adapter.
args=()
while IFS= read -r path; do args+=("$path"); done < "$TMP/archives.txt"
xcrun libtool -static -no_warning_for_no_symbols -o "$TMP/libSwiftFrontend.a" "$TMP/CompilerModule.o" "${args[@]}"
printf '%s\n' '_ipmlxd_swift_frontend' > "$TMP/exports.txt"
printf '%s\n' 'private let marker = 1' > "$TMP/Module.swift"
xcrun --sdk iphoneos swiftc -swift-version 5 -emit-library -parse-as-library -module-name IPMLXDSwiftCompiler \
  -target arm64-apple-ios17.0 -sdk "$SDK" "$TMP/Module.swift" \
  -L "$TMP" -lSwiftFrontend -lc++ \
  -Xlinker -u -Xlinker _ipmlxd_swift_frontend \
  -Xlinker -exported_symbols_list -Xlinker "$TMP/exports.txt" \
  -Xlinker -install_name -Xlinker @rpath/IPMLXDSwiftCompiler.framework/IPMLXDSwiftCompiler \
  -Xlinker -dead_strip -o "$FW/IPMLXDSwiftCompiler"
cat > "$FW/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.ipmlxd.lab.swiftcompiler</string>
<key>CFBundleName</key><string>IPMLXDSwiftCompiler</string>
<key>CFBundleExecutable</key><string>IPMLXDSwiftCompiler</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>MinimumOSVersion</key><string>17.0</string>
<key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
</dict></plist>
PLIST
/usr/libexec/PlistBuddy -c "Set :MinimumOSVersion 17.0" "$APP/Info.plist"
plutil -lint "$APP/Info.plist" "$FW/Info.plist"
cp "$SRC/swift/LICENSE.txt" "$APP/Swift-LICENSE.txt"
cp "$SRC/llvm-project/llvm/LICENSE.TXT" "$APP/Swift-LLVM-LICENSE.txt"
cp "$UPSTREAM/LICENSE" "$APP/Swift-build-reference-LICENSE.txt"
cp "$ROOT/SwiftExperiment/README.md" "$APP/Swift-SOURCE-NOTICE.txt"
xcrun lipo "$FW/IPMLXDSwiftCompiler" -verify_arch arm64
xcrun vtool -show-build "$FW/IPMLXDSwiftCompiler"
xcrun otool -L "$FW/IPMLXDSwiftCompiler"
# The framework must expose only the C adapter, never its LLVM/Swift C++ symbols.
xcrun nm -gjU "$FW/IPMLXDSwiftCompiler" > "$TMP/actual-exports.txt"
grep -qx _ipmlxd_swift_frontend "$TMP/actual-exports.txt"
test "$(wc -l < "$TMP/actual-exports.txt" | tr -d ' ')" = 1
if codesign -dv "$FW/IPMLXDSwiftCompiler" 2>/dev/null; then codesign --remove-signature "$FW/IPMLXDSwiftCompiler"; fi
(cd "$OUT" && zip -qr ipmlxd-unified-unsigned.ipa Payload && unzip -t ipmlxd-unified-unsigned.ipa)
# Verify exactly one top-level app and the required compiler framework.
python3 - "$OUT/ipmlxd-unified-unsigned.ipa" "$ROOT/Sources/Info.plist" <<'PY'
import zipfile,sys,plistlib
with zipfile.ZipFile(sys.argv[1]) as z:
    apps={n.split('/')[1] for n in z.namelist() if n.startswith('Payload/') and n.count('/')>=2}
    assert apps=={'ipmlxd.app'}, apps
    assert 'Payload/ipmlxd.app/Frameworks/IPMLXDSwiftCompiler.framework/IPMLXDSwiftCompiler' in z.namelist()
    p=plistlib.loads(z.read('Payload/ipmlxd.app/Info.plist'))
    assert p['CFBundleIdentifier']=='com.ipmlxd.lab'
    with open(sys.argv[2], 'rb') as f:
        expected=plistlib.load(f)
    for key in ('CFBundleIdentifier','CFBundleShortVersionString','CFBundleVersion'):
        assert p[key]==expected[key], (key,p[key],expected[key])
    assert p['MinimumOSVersion']=='17.0'
PY
