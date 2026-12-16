# ipmlxd — Compiler Lab v4.0 (experimental)

Native LLVM, Clang and Mach-O LLD 19.1.7 for stock iOS ARM64 (iOS 16+). No JIT, compiler subprocesses or execution of generated code inside the lab.

## Verified device milestones
- Build #8: LLVM IR -> 512-byte Mach-O ARM64 object.
- Build #12: C17 -> 392-byte object.
- Build #13: C++17 -> 472 bytes, C++20 -> 376 bytes, and LLD linked two C objects into a 32,976-byte MH_EXECUTE on the user's iPhone 15 Pro Max.

## New UIKit experiment
1. Obtain your own authorized device iPhoneOS SDK from Xcode, preferably iOS 18.5 to match the current CI toolchain. Transfer its extracted directory to Files, preserving framework headers, text-based library stubs and relative symlinks. A simulator SDK or ZIP is not accepted.
2. Tap Import SDK and select the SDK folder. It is copied into the app's private Application Support directory; the SDK is not bundled or distributed by this project.
3. Select UIKit, keep the example Objective-C source and tap Build IPA. Clang uses the SDK and bundled open-source Clang headers; LLD links UIKit/Foundation/libobjc/libSystem. The app writes a local Demo-unsigned.ipa with Payload/Demo.app/Demo and Info.plist.
4. Export the IPA, sign it with your normal authorized installation method, install, and check for the text "Built on iPhone!". The generated archive is not provisioned or distribution-signed. This whole new path requires device testing.

Projects saves named UIKit main.m files in Documents/Projects and opens saved sources. The demo target has a fixed bundle identifier and build output. LLD mode now allocates equal height to both source editors. Existing IR/C/C++ modes remain freestanding, without SDK or C++ standard library support.

## Build
GitHub Actions compiles and caches LLVM/Clang/LLD before packaging. The lab IPA does not include Apple's SDK; only upstream Clang builtin headers are bundled. Swift, arbitrary project build settings, multi-file UIKit projects and signing/installation inside the lab are not implemented. Compile trusted inputs only. A successful CI build is not proof of the new SDK path or generated app execution.
