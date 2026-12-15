#!/usr/bin/env bash
set -euxo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
if [[ ! -d upstream/.git ]]; then
  git clone --depth 1 --branch llvmorg-19.1.7 https://github.com/llvm/llvm-project.git upstream
fi
if [[ "$(git -C upstream describe --tags --exact-match HEAD)" != llvmorg-19.1.7 ]]; then
  echo "Unexpected LLVM revision" >&2; exit 1
fi
COMMON=(-G Ninja -DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache -DCMAKE_BUILD_TYPE=Release -DLLVM_TARGETS_TO_BUILD=AArch64 -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_TERMINFO=OFF -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_CURL=OFF -DLLVM_ENABLE_BINDINGS=OFF)
cmake -S upstream/llvm -B build-host "${COMMON[@]}"
cmake --build build-host --target llvm-tblgen --parallel 3
cmake -S upstream/llvm -B build-ios "${COMMON[@]}" -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$SDK" -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 -DLLVM_TABLEGEN="$ROOT/build-host/bin/llvm-tblgen" -DLLVM_BUILD_TOOLS=OFF -DLLVM_ENABLE_BACKTRACES=OFF -DLLVM_DEFAULT_TARGET_TRIPLE=arm64-apple-ios16.0
cmake --build build-ios --target LLVMAArch64CodeGen LLVMAArch64AsmParser LLVMIRReader LLVMAnalysis --parallel 3
mkdir -p dist/Payload/ipmlxd.app
APP="$ROOT/dist/Payload/ipmlxd.app"
xcrun --sdk iphoneos clang++ -target arm64-apple-ios16.0 -isysroot "$SDK" -fobjc-arc -std=c++17 -Iupstream/llvm/include -Ibuild-ios/include Sources/main.mm -Wl,-dead_strip build-ios/lib/libLLVM*.a -framework UIKit -framework Foundation -o "$APP/ipmlxd"
cp Sources/Info.plist "$APP/"
cp upstream/llvm/LICENSE.TXT "$APP/LLVM-LICENSE.txt"
xcrun vtool -show-build "$APP/ipmlxd"
file "$APP/ipmlxd"
(cd dist && zip -qr ipmlxd-unsigned.ipa Payload)
