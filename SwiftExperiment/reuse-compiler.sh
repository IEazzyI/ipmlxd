#!/usr/bin/env bash
# Reuse only the native Swift module from the successful, pinned Build 43 run.
# The base IPA (editor, Clang, projects) is freshly compiled for this commit.
set -Eeuo pipefail
trap 'echo "::error::Swift packaging failed at line $LINENO: $BASH_COMMAND" >&2' ERR
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BASE="$1"
PRIOR="$2"
OUT="$ROOT/unified-dist"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
test "$(git -C "$ROOT" hash-object SwiftExperiment/CompilerModule.cpp)" = dee6943fe2d9a74082ee6240f89835c772fccf3d
rm -rf "$OUT"
mkdir -p "$OUT" "$TMP/old"
unzip -q "$BASE" -d "$OUT"
unzip -q "$PRIOR" -d "$TMP/old"
APP="$OUT/Payload/ipmlxd.app"
OLD="$TMP/old/Payload/ipmlxd.app"
FW="Frameworks/IPMLXDSwiftCompiler.framework"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$OLD/Info.plist")" = com.ipmlxd.lab
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$OLD/Info.plist")" = 0.4.10
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")" = com.ipmlxd.lab
for key in CFBundleShortVersionString CFBundleVersion; do
    expected="$(/usr/libexec/PlistBuddy -c "Print :$key" "$ROOT/Sources/Info.plist")"
    actual="$(/usr/libexec/PlistBuddy -c "Print :$key" "$APP/Info.plist")"
    if [ "$actual" != "$expected" ]; then
        echo "::error::Base IPA $key is $actual, expected $expected"
        exit 1
    fi
done
test -f "$APP/ipmlxd"
test -f "$OLD/$FW/IPMLXDSwiftCompiler"
test -f "$OLD/SwiftResources/clang/include/stddef.h"
mkdir -p "$APP/Frameworks"
for name in IPMLXDSwiftCompiler IPMLXDSourceKit IPMLXDFormatter; do
    framework="Frameworks/$name.framework"
    test -f "$OLD/$framework/$name"
    cp -R "$OLD/$framework" "$APP/Frameworks/"
    xcrun lipo "$APP/$framework/$name" -verify_arch arm64
    cmp "$OLD/$framework/$name" "$APP/$framework/$name"
    plutil -lint "$APP/$framework/Info.plist"
done
cp -R "$OLD/SwiftFormatLicenses" "$APP/"
cp "$OLD/SwiftFormat-Package.resolved" "$APP/"
cp -R "$OLD/SwiftResources" "$APP/"
for name in Swift-LICENSE.txt Swift-LLVM-LICENSE.txt Swift-build-reference-LICENSE.txt Swift-SOURCE-NOTICE.txt; do
    cp "$OLD/$name" "$APP/$name"
done
/usr/libexec/PlistBuddy -c "Set :MinimumOSVersion 17.0" "$APP/Info.plist"
plutil -lint "$APP/Info.plist" "$APP/$FW/Info.plist"
xcrun lipo "$APP/$FW/IPMLXDSwiftCompiler" -verify_arch arm64
xcrun nm -gjU "$APP/$FW/IPMLXDSwiftCompiler" > "$TMP/exports.txt"
grep -qx _ipmlxd_swift_frontend "$TMP/exports.txt"
test "$(wc -l < "$TMP/exports.txt" | tr -d ' ')" = 1
cmp "$OLD/$FW/IPMLXDSwiftCompiler" "$APP/$FW/IPMLXDSwiftCompiler"
(cd "$OUT" && zip -qr ipmlxd-unified-unsigned.ipa Payload && unzip -t ipmlxd-unified-unsigned.ipa)
python3 - "$OUT/ipmlxd-unified-unsigned.ipa" "$ROOT/Sources/Info.plist" <<'PY'
import zipfile,sys,plistlib
with zipfile.ZipFile(sys.argv[1]) as z:
    apps={n.split('/')[1] for n in z.namelist() if n.startswith('Payload/') and n.count('/')>=2}
    assert apps=={'ipmlxd.app'}, apps
    prefix='Payload/ipmlxd.app/'
    for name in ("IPMLXDSwiftCompiler","IPMLXDSourceKit","IPMLXDFormatter"):
        assert prefix+f"Frameworks/{name}.framework/{name}" in z.namelist()
    p=plistlib.loads(z.read(prefix+'Info.plist'))
    assert p['CFBundleIdentifier']=='com.ipmlxd.lab'
    with open(sys.argv[2], 'rb') as f:
        expected=plistlib.load(f)
    for key in ('CFBundleIdentifier','CFBundleShortVersionString','CFBundleVersion'):
        assert p[key]==expected[key], (key,p[key],expected[key])
    assert p['MinimumOSVersion']=='17.0'
print(f"PASS: one fresh ipmlxd v{p['CFBundleShortVersionString']} app with byte-identical Build 43 Swift framework")
PY
