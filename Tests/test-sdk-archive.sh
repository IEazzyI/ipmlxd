#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
xcrun --sdk macosx clang++ -std=c++17 -fobjc-arc -framework Foundation -framework CoreGraphics -framework ImageIO -lz Sources/SDKArchive.mm Tests/SDKArchiveTest.mm -o "$TMP/test-sdk"
python3 - "$TMP" <<'PY'
import pathlib, sys, zipfile, stat
p = pathlib.Path(sys.argv[1])
def link(z, path, target):
    i = zipfile.ZipInfo(path)
    i.create_system = 3
    i.external_attr = (stat.S_IFLNK | 0o777) << 16
    z.writestr(i, target)
for name in ('valid', 'nested', 'escape', 'linkescape', 'duplicate', 'corrupt'):
    with zipfile.ZipFile(p / (name + '.zip'), 'w', compression=zipfile.ZIP_DEFLATED) as z:
        prefix = '' if name == 'valid' else 'iPhoneOS.sdk/'
        z.writestr(prefix + 'usr/include/marker.h', 'hello')
        if name == 'nested':
            link(z, prefix + 'usr/include/alias.h', 'marker.h')
        if name == 'escape':
            z.writestr('../outside', 'no')
        if name == 'linkescape':
            link(z, prefix + 'usr/include/alias.h', '../../../../outside')
        if name == 'duplicate':
            z.writestr(prefix + 'usr/include/MARKER.h', 'no')
f = p / 'corrupt.zip'
b = bytearray(f.read_bytes())
# Corrupt compressed content, not the central directory.
name_len = int.from_bytes(b[26:28], 'little')
extra_len = int.from_bytes(b[28:30], 'little')
b[30+name_len+extra_len] ^= 0xff
f.write_bytes(b)
PY
for kind in valid nested escape linkescape duplicate corrupt; do
  expected=fail
  case "$kind" in valid|nested) expected=pass;; esac
  "$TMP/test-sdk" "$TMP/$kind.zip" "$TMP/install-$kind" "$expected"
done
test ! -e "$TMP/outside"
echo "SDK archive smoke tests passed"
