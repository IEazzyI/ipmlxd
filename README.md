# ipmlxd — Baseline v1

Experimental native LLVM code generation on stock iOS ARM64. No JIT, no subprocesses, no execution of generated code. Initial target: iOS 16+, iPhone 15 Pro Max. LLVM 19.1.7 is a pinned experimental starting point, not a claim of Swift compatibility.

The CI builds LLVM from upstream sources and embeds it into a UIKit application. On device, tap Generate to compile editable LLVM IR into a Mach-O object in Documents. Export the object and log using Files. An unsigned IPA must be signed by the user's installation method before launch.

Status: experimental; CI and physical-device results must be verified separately. Swift frontend, Clang frontend, linker and arbitrary IPA compilation are not implemented yet.
