#!/usr/bin/env bash
# Build pinned native signing engine for iPhone.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
ZREV=9299685bab7ef99827e06e5dfda93af747386590
OREV=67b5686b4419b4cb8caa502711c41815f5279751
mkdir -p signing-build
fetch() {
    local url="$1" dir="$2" rev="$3"
    if [[ ! -d "$dir/.git" ]]; then
        mkdir -p "$dir"
        git -C "$dir" init -q
        git -C "$dir" remote add origin "$url"
        git -C "$dir" fetch --depth 1 origin "$rev"
        git -C "$dir" checkout --detach FETCH_HEAD
    fi
    test "$(git -C "$dir" rev-parse HEAD)" = "$rev"
}
fetch https://github.com/zhlynn/zsign.git signing-build/zsign "$ZREV"
fetch https://github.com/openssl/openssl.git signing-build/openssl "$OREV"
# Disable desktop-only csreq inspection via popen on iOS.
python3 - <<'PY'
from pathlib import Path
p=Path('signing-build/zsign/src/signing.cpp')
s=p.read_text()
a='#ifndef _WIN32\n\tif (ZFile::IsFileExists("/usr/bin/csreq"))'
b='#if !defined(_WIN32) && !defined(IPMLXD_IOS)\n\tif (ZFile::IsFileExists("/usr/bin/csreq"))'
assert a in s or b in s
p.write_text(s.replace(a,b))
p=Path('signing-build/zsign/src/openssl.h')
s=p.read_text()
if '~ZSignAsset()' not in s: s=s.replace('ZSignAsset();','ZSignAsset();\n\t~ZSignAsset();')
p.write_text(s)
p=Path('signing-build/zsign/src/openssl.cpp')
s=p.read_text()
if 'ZSignAsset::~ZSignAsset()' not in s:
    s+='\nZSignAsset::~ZSignAsset() {\n EVP_PKEY_free((EVP_PKEY*)m_evpPKey);\n X509_free((X509*)m_x509Cert);\n sk_X509_pop_free((STACK_OF(X509)*)m_caCerts, X509_free);\n}\n'
p.write_text(s)
PY
if [[ ! -s signing-build/openssl/libcrypto.a ]]; then
    (
        cd signing-build/openssl
        export IPHONEOS_DEPLOYMENT_TARGET=16.0
        perl Configure ios64-xcrun no-shared no-module no-dso no-engine no-tests no-apps no-asm -miphoneos-version-min=16.0
        make -j 4 build_libs
    )
fi
xcrun lipo signing-build/openssl/libcrypto.a -verify_arch arm64
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
Z="$ROOT/signing-build/zsign/src"
O="$ROOT/signing-build/openssl"
OBJ="$ROOT/signing-build/objects"
mkdir -p "$OBJ"
for source in "$Z"/{archo,bundle,macho,openssl,signing}.cpp "$Z"/common/{fs,json,log,sha,timer,util}.cpp; do
    xcrun --sdk iphoneos clang++ -target arm64-apple-ios16.0 -isysroot "$SDK" -std=c++17 -O2 -DIPMLXD_IOS -I"$Z" -I"$Z/common" -I"$O/include" -c "$source" -o "$OBJ/$(basename "$source" .cpp).o"
done
xcrun libtool -static -o signing-build/libipmlxd-zsign.a "$OBJ"/*.o
xcrun lipo signing-build/libipmlxd-zsign.a -verify_arch arm64
echo 'PASS: native signing engine built'
