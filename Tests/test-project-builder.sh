#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
python3 - "$TMP" <<'PY'
import sys, pathlib, struct, zlib, base64, json, zipfile
root=pathlib.Path(sys.argv[1])
def chunk(t,d):
    return struct.pack(">I",len(d))+t+d+struct.pack(">I",zlib.crc32(t+d))
icons={}
for name,n in [('AppIcon60x60@2x.png',120),('AppIcon60x60@3x.png',180),('AppIcon76x76@2x.png',152),('AppIcon83.5x83.5@2x.png',167)]:
    png=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',n,n,8,2,0,0,0))+chunk(b'IDAT',zlib.compress((b'\0'+b'\x11\x77\xcc'*n)*n))+chunk(b'IEND',b'')
    icons[name]=base64.b64encode(png).decode()
(root/'icons.json').write_text(json.dumps(icons))
with zipfile.ZipFile(root/'unsafe.zip','w') as z:
    z.writestr('../outside.m','unsafe')
PY
xcrun --sdk macosx clang++ -std=c++17 -fobjc-arc -framework Foundation -lz Sources/AppBuilder.mm Sources/SDKArchive.mm Tests/ProjectBuilderTest.mm -o "$TMP/test-builder"
"$TMP/test-builder" "$TMP"
python3 - "$TMP" <<'PY'
import sys, zipfile, plistlib, pathlib, json, base64
root=pathlib.Path(sys.argv[1])
icons=json.loads((root/'icons.json').read_text())
with zipfile.ZipFile(root/'Demo-unsigned.ipa') as z:
    assert z.testzip() is None
    prefix='Payload/Demo.app/'
    assert set(z.namelist()) == {prefix+n for n in ['Demo','Info.plist',*icons]}
    p = plistlib.loads(z.read(prefix+'Info.plist'))
    assert p['CFBundleIdentifier'] == 'com.ipmlxd.multitest'
    assert p['CFBundleDisplayName'] == 'Multi Test'
    assert p['CFBundleShortVersionString'] == '2.3'
    assert p['CFBundleVersion'] == '9'
    assert p['CFBundleIcons']['CFBundlePrimaryIcon']['CFBundleIconFiles']==['AppIcon60x60']
    assert p['CFBundleIcons~ipad']['CFBundlePrimaryIcon']['CFBundleIconFiles']==['AppIcon60x60','AppIcon76x76','AppIcon83.5x83.5']
    assert z.getinfo(prefix+'Demo').external_attr >> 16 & 0o111
    for name,data in icons.items():
        assert z.read(prefix+name)==base64.b64decode(data)
with zipfile.ZipFile(root/'Roundtrip.zip') as z:
    assert z.testzip() is None
    assert set(z.namelist())=={'main.m','Helper.h','Helper.m','project.json'}
print('PASS: project ZIP roundtrip, path rejection, multi-file staging, custom icons and IPA metadata (mock compiler/linker)')
PY
