# Unified ipmlxd Swift compiler module (v0.5.6)

The Swift module is built into the one existing ipmlxd application with bundle identifier com.ipmlxd.lab. The Swift and SwiftUI editor modes compile to ARM64 Mach-O object files. They use a private framework whose exported symbols are restricted to one C entry point. LLVM 19 remains in the main app for the existing C, C++, IR and UIKit modes. The device IPA requires iOS 17 or later, and the installer must sign the app and embedded framework. No separately installed Swift Lab is required.

The build uses Appwright's published build recipe and pinned scripts/patches at https://github.com/blackpaw-studio/appwright/tree/ff7a8c7ac4ee30b76c5ba04ae414f54d06307728 (AGPL-3.0), and Swift/LLVM upstream source (see pinned revisions in the workflow). CompilerModule.cpp is the ipmlxd adapter; the Appwright app, runtime and ToolchainShim are not linked. Review the licensing of the upstream patches and distribution obligations before releasing binaries; no license change to the main ipmlxd source is implied. The framework and merged app require device validation, including potential conflicts between the two LLVM versions. No release is represented as tested.

The Swift SDK is stored separately from the UIKit SDK when imported from Files. A compatible installed SDK may be reused; the compiler requires Swift modules and a matching Xcode 27.2 / Swift 6.4.2 SDK. Swift module compilation does not yet implement linking the generated Swift code or building its IPA, multi-file Swift projects or arbitrary macro plugins. CI performs a host smoke check, builds the native compiler and checks that the final archive contains exactly one application. Device validation is separate.

The old standalone Probe.swift and Info.plist are historical experiments and are not built by this workflow.

## 0.4.2 integration
The historical limitations above describe v0.5.6. The main app now implements experimental multi-file Swift workspaces and unsigned IPA linking/packaging; the pinned compiler framework ABI is unchanged. Device testing remains pending.
