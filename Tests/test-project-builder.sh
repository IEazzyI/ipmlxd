#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
xcrun --sdk macosx clang++ -std=c++17 -fobjc-arc -framework Foundation -lz Sources/AppBuilder.mm Tests/ProjectBuilderTest.mm -o "$TMP/test-builder"
"$TMP/test-builder" "$TMP"
python3 - "$TMP/Demo-unsigned.ipa" <<'PY'
import sys, zipfile, plistlib
with zipfile.ZipFile(sys.argv[1]) as z:
    assert z.testzip() is None
    assert set(z.namelist()) == {'Payload/Demo.app/Demo','Payload/Demo.app/Info.plist'}
    p = plistlib.loads(z.read('Payload/Demo.app/Info.plist'))
    assert p['CFBundleIdentifier'] == 'com.ipmlxd.multitest'
    assert p['CFBundleDisplayName'] == 'Multi Test'
    assert p['CFBundleShortVersionString'] == '2.3'
    assert p['CFBundleVersion'] == '9'
    assert z.getinfo('Payload/Demo.app/Demo').external_attr >> 16 & 0o111
print('PASS: multi-file staging, IPA ZIP and bundle metadata (mock compiler/linker)')
PY
