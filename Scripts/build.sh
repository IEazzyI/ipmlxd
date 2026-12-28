#!/usr/bin/env bash
set -euxo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
JOBS="${BUILD_JOBS:-3}"
MODE="${1:---all}"
case "$MODE" in --all|--libraries-only|--package-only) ;; *) echo "Unknown mode: $MODE" >&2; exit 2 ;; esac
if [[ "$MODE" != --package-only ]]; then
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
cmake --version
ninja --version
df -h .
if [[ ! -d upstream/.git ]]; then
  git clone --depth 1 --branch llvmorg-19.1.7 https://github.com/llvm/llvm-project.git upstream
fi
if [[ "$(git -C upstream describe --tags --exact-match HEAD)" != llvmorg-19.1.7 ]]; then
  echo "Unexpected LLVM revision" >&2; exit 1
fi
COMMON=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DLLVM_TARGETS_TO_BUILD=AArch64 "-DLLVM_ENABLE_PROJECTS=clang;lld" -DLLD_INCLUDE_TESTS=OFF -DCLANG_INCLUDE_TESTS=OFF -DCLANG_INCLUDE_DOCS=OFF -DCLANG_ENABLE_ARCMT=OFF -DCLANG_ENABLE_STATIC_ANALYZER=OFF -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_TERMINFO=OFF -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_CURL=OFF -DLLVM_ENABLE_BINDINGS=OFF)
if command -v ccache >/dev/null 2>&1; then
  COMMON+=(-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache)
else
  COMMON+=(-DCMAKE_C_COMPILER_LAUNCHER= -DCMAKE_CXX_COMPILER_LAUNCHER=)
  echo "ccache unavailable; continuing without compiler object cache"
fi
cmake -S upstream/llvm -B build-host "${COMMON[@]}"
cmake --build build-host --target llvm-tblgen clang-tblgen clang-resource-headers --parallel "$JOBS"
# LLVM releases may split the minimal TableGen tool from the full executable.
if ninja -C build-host -t targets all | grep -E "^llvm-min-tblgen:" >/dev/null; then
  cmake --build build-host --target llvm-min-tblgen --parallel "$JOBS"
fi
file build-host/bin/llvm-tblgen build-host/bin/clang-tblgen
## iOS CMake defaults executables to application bundles. LLVM TableGen requires regular executable targets.
cmake -S upstream/llvm -B build-ios "${COMMON[@]}" -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_MACOSX_BUNDLE:BOOL=OFF -DCMAKE_OSX_SYSROOT="$SDK" -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 -DLLVM_NATIVE_TOOL_DIR="$ROOT/build-host/bin" -DLLVM_TABLEGEN="$ROOT/build-host/bin/llvm-tblgen" -DCLANG_TABLEGEN="$ROOT/build-host/bin/clang-tblgen" -DCLANG_BUILD_TOOLS=OFF -DLLVM_HOST_TRIPLE=arm64-apple-ios16.0 -DLLVM_ENABLE_PLUGINS=OFF -DLLVM_BUILD_TOOLS=OFF -DLLVM_ENABLE_BACKTRACES=OFF -DLLVM_DEFAULT_TARGET_TRIPLE=arm64-apple-ios16.0
cmake --build build-ios --target LLVMAArch64CodeGen LLVMAArch64AsmParser LLVMIRReader LLVMAnalysis clangFrontend clangCodeGen clangFormat lldMachO --parallel "$JOBS"
df -h .
fi
if [[ "$MODE" == --libraries-only ]]; then exit 0; fi
rm -rf dist/Payload dist/ipmlxd-unsigned.ipa
mkdir -p dist/Payload/ipmlxd.app
APP="$ROOT/dist/Payload/ipmlxd.app"
bash Scripts/build-signing.sh
xcrun --sdk iphoneos clang++ -target arm64-apple-ios16.0 -isysroot "$SDK" -fobjc-arc -std=c++17 -fno-rtti -fno-exceptions -Iupstream/llvm/include -Ibuild-ios/include -Iupstream/clang/include -Ibuild-ios/tools/clang/include -Iupstream/lld/include -Ibuild-ios/tools/lld/include Sources/main.mm Sources/ClangBridge.mm Sources/LinkerBridge.mm Sources/AppBuilder.mm Sources/SDKArchive.mm Sources/SourcePreview.mm Sources/SigningBridge.mm Sources/AIChatWeb.mm -Isigning-build/zsign/src -Isigning-build/zsign/src/common -Isigning-build/openssl/include -Wl,-dead_strip signing-build/libipmlxd-zsign.a signing-build/openssl/libcrypto.a build-ios/lib/liblldMachO.a build-ios/lib/liblldCommon.a build-ios/lib/libclang*.a build-ios/lib/libLLVM*.a -framework UIKit -framework Foundation -framework CoreGraphics -framework ImageIO -framework CoreFoundation -framework UniformTypeIdentifiers -framework Security -framework WebKit -lz -o "$APP/ipmlxd"
mkdir -p "$APP/ClangResources/include"
RESOURCE_HEADERS="$ROOT/build-host/lib/clang/19/include"
test -f "$RESOURCE_HEADERS/stddef.h"
cp -R "$RESOURCE_HEADERS/." "$APP/ClangResources/include/"
# The embedded LLD runs without the Clang driver. Supply its iOS builtins explicitly.
RT="$(xcrun --sdk iphoneos clang -print-resource-dir)/lib/darwin/libclang_rt.ios.a"
BUILTINS="$APP/ClangResources/libclang_rt.ios.a"
test -s "$RT"
cp "$RT" "$BUILTINS"
# Force a reference to the availability helper emitted by SwiftUI on device.
(
  probe="$(mktemp -d)"
  trap 'rm -rf "$probe"' EXIT
  cat > "$probe/check.c" <<'EOF'
extern int __isPlatformVersionAtLeast(unsigned, unsigned, unsigned, unsigned);
int main(void) { return __isPlatformVersionAtLeast(2, 17, 0, 0); }
EOF
  xcrun --sdk iphoneos clang -target arm64-apple-ios17.0 -isysroot "$SDK" -c "$probe/check.c" -o "$probe/check.o"
  xcrun --sdk iphoneos ld -arch arm64 -platform_version ios 17.0 "$(xcrun --sdk iphoneos --show-sdk-version)" \
    -syslibroot "$SDK" -e _main "$probe/check.o" "$BUILTINS" -lSystem -o "$probe/check"
)
cp Sources/History.txt "$APP/History.txt"
bash Tests/make-xcfixture.sh "$APP/StaticTest.zip"
cp Sources/Info.plist "$APP/"
python3 Scripts/package-ai-chat.py "$APP"
python3 Scripts/render-app-icon.py "$APP"
sips -z 120 120 "$APP/AppIcon1024.png" --out "$APP/AppIcon60x60@2x.png"
sips -z 180 180 "$APP/AppIcon1024.png" --out "$APP/AppIcon60x60@3x.png"
sips -z 76 76 "$APP/AppIcon1024.png" --out "$APP/AppIcon76x76.png"
sips -z 152 152 "$APP/AppIcon1024.png" --out "$APP/AppIcon76x76@2x.png"
sips -z 167 167 "$APP/AppIcon1024.png" --out "$APP/AppIcon83.5x83.5@2x.png"
test -s "$APP/AppIcon60x60@3x.png"
plutil -lint "$APP/Info.plist"
cp upstream/llvm/LICENSE.TXT "$APP/LLVM-LICENSE.txt"
cp upstream/clang/LICENSE.TXT "$APP/Clang-LICENSE.txt"
cp upstream/lld/LICENSE.TXT "$APP/LLD-LICENSE.txt"
cp signing-build/zsign/LICENSE "$APP/zsign-LICENSE.txt"
cp signing-build/openssl/LICENSE.txt "$APP/OpenSSL-LICENSE.txt"
xcrun vtool -show-build "$APP/ipmlxd"
file "$APP/ipmlxd"
xcrun lipo "$APP/ipmlxd" -verify_arch arm64
xcrun otool -L "$APP/ipmlxd"
# The install method must sign the resulting IPA.
if codesign -dv "$APP/ipmlxd" 2>/dev/null; then
  codesign --remove-signature "$APP/ipmlxd"
fi
(cd dist && zip -qr ipmlxd-unsigned.ipa Payload && unzip -t ipmlxd-unsigned.ipa)
