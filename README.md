# ipmlxd — Compiler Lab v3.0 (experimental)

Native LLVM, Clang and Mach-O LLD 19.1.7 for stock iOS ARM64, deployment target iOS 16+. No JIT, compiler subprocesses or execution of generated code.

## Verified milestones
- Build #8: on iPhone 15 Pro Max the user reported PASS for LLVM IR -> a 512-byte Mach-O ARM64 object.
- Build #12 (4556a3f): on the same device the user reported PASS for C17 -> a 392-byte Mach-O ARM64 object.

## Experimental v3
Select IR, C17, C++17, C++20 or LLD. The C++ modes use the actual embedded Clang frontend, with no standard/SDK headers, exceptions or RTTI. LLD mode compiles two editable C translation units and attempts to link them into an ARM64 MH_EXECUTE file using the in-process Mach-O linker. The test deliberately avoids system libraries and is not an installable app or a runnable program. A successful Mach-O header check alone does not establish executability.

Use Export after a successful build to share object files, the linked Mach-O and logs. Files are stored in Documents; the editor provides basic keyword highlighting, not a full language parser.

## Build and limitations
CI builds the libraries for iOS and saves the completed build cache before IPA packaging. Download and sign the unsigned IPA with your own installation method. C++ and LLD are unverified on iPhone until physical device tests pass. No SDK support, Swift frontend, local IPA signing/installation or execution of generated code. Compile trusted inputs only: this is not an isolation boundary.
