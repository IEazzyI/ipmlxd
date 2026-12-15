#!/usr/bin/env bash
set -euxo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
JOBS="${BUILD_JOBS:-3}"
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
COMMON=(-G Ninja -DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache -DCMAKE_BUILD_TYPE=Release -DLLVM_TARGETS_TO_BUILD=AArch64 -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_TERMINFO=OFF -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_CURL=OFF -DLLVM_ENABLE_BINDINGS=OFF)
cmake -S upstream/llvm -B build-host "${COMMON[@]}"
cmake --build build-host --target llvm-tblgen --parallel "$JOBS"
# LLVM releases may split the minimal TableGen tool from the full executable.
if ninja -C build-host -t targets all | grep -E "^llvm-min-tblgen:" >/dev/null; then
  cmake --build build-host --target llvm-min-tblgen --parallel "$JOBS"
fi
file build-host/bin/llvm-tblgen
## iOS CMake defaults executables to application bundles. LLVM TableGen requires regular executable targets.
cmake -S upstream/llvm -B build-ios "${COMMON[@]}" -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_MACOSX_BUNDLE:BOOL=OFF -DCMAKE_OSX_SYSROOT="$SDK" -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 -DLLVM_NATIVE_TOOL_DIR="$ROOT/build-host/bin" -DLLVM_TABLEGEN="$ROOT/build-host/bin/llvm-tblgen" -DLLVM_HOST_TRIPLE=arm64-apple-ios16.0 -DLLVM_ENABLE_PLUGINS=OFF -DLLVM_BUILD_TOOLS=OFF -DLLVM_ENABLE_BACKTRACES=OFF -DLLVM_DEFAULT_TARGET_TRIPLE=arm64-apple-ios16.0
cmake --build build-ios --target LLVMAArch64CodeGen LLVMAArch64AsmParser LLVMIRReader LLVMAnalysis --parallel "$JOBS"
rm -rf dist/Payload dist/ipmlxd-unsigned.ipa
mkdir -p dist/Payload/ipmlxd.app
APP="$ROOT/dist/Payload/ipmlxd.app"
xcrun --sdk iphoneos clang++ -target arm64-apple-ios16.0 -isysroot "$SDK" -fobjc-arc -std=c++17 -Iupstream/llvm/include -Ibuild-ios/include Sources/main.mm -Wl,-dead_strip build-ios/lib/libLLVM*.a -framework UIKit -framework Foundation -framework CoreFoundation -o "$APP/ipmlxd"
cp Sources/Info.plist "$APP/"
plutil -lint "$APP/Info.plist"
cp upstream/llvm/LICENSE.TXT "$APP/LLVM-LICENSE.txt"
xcrun vtool -show-build "$APP/ipmlxd"
file "$APP/ipmlxd"
xcrun lipo -verify_arch arm64 "$APP/ipmlxd"
xcrun otool -L "$APP/ipmlxd"
# The install method must sign the resulting IPA.
if codesign -dv "$APP/ipmlxd" 2>/dev/null; then
  codesign --remove-signature "$APP/ipmlxd"
fi
(cd dist && zip -qr ipmlxd-unsigned.ipa Payload && unzip -t ipmlxd-unsigned.ipa)
