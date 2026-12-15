# ipmlxd — Compiler Lab v2.0 (experimental)

Native LLVM and Clang code generation on stock iOS ARM64. LLVM/Clang 19.1.7, deployment target iOS 16+. No JIT, no compiler subprocesses, no execution of generated code.

## Verified baseline
Build #8 (commit 44f167bb7294de96d9e890b22f1577dd443b3588) produced an unsigned IPA; the user reported a successful LLVM IR test on iPhone 15 Pro Max with a 512-byte ARM64 Mach-O object (MH_OBJECT). The previous IPA remains available from the build artifacts.

## New experimental C17 mode
The app embeds Clang's CompilerInstance and EmitObjAction and invokes the frontend directly. Select C17 / Clang or LLVM IR, edit the sample, and tap Generate ARM64 object. C17 saves input.c, output-c.o and result-c.txt in Documents. LLVM IR retains output.o and result.txt. The result checks Mach-O magic, CPU and object file type; diagnostics are displayed in the log. The current C mode is freestanding without standard or SDK headers: try simple functions, structs and loops. C++ mode, SDK support, Swift, linking and executable signing are not implemented. This is not a sandbox for malicious inputs.

## Build
GitHub Actions compiles the libraries for iOS and saves the completed library cache before linking and packaging the unsigned IPA. Download and sign with your own installation method. Test on a physical iPhone; successful CI does not establish runtime correctness.
