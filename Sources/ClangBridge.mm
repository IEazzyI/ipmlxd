#import <Foundation/Foundation.h>

// Apple Objective-C built-in Interface Builder macros collide with
// the names of Clang AST attributes. This translation unit does not
// declare any Interface Builder outlets or actions.
#ifdef IBAction
#undef IBAction
#endif
#ifdef IBOutlet
#undef IBOutlet
#endif
#ifdef IBOutletCollection
#undef IBOutletCollection
#endif
#include "clang/Basic/Diagnostic.h"
#include "clang/CodeGen/CodeGenAction.h"
#include "clang/Frontend/CompilerInstance.h"
#include "clang/Frontend/CompilerInvocation.h"
#include "llvm/ADT/SmallString.h"
#include "llvm-c/Target.h"
#include <mach-o/loader.h>
#include <mach/machine.h>
#include <memory>
#include <string>

namespace {
class LabDiagnostics final : public clang::DiagnosticConsumer {
    std::string &log;
public:
    explicit LabDiagnostics(std::string &out) : log(out) {}
    void HandleDiagnostic(clang::DiagnosticsEngine::Level level,
                          const clang::Diagnostic &info) override {
        clang::DiagnosticConsumer::HandleDiagnostic(level, info);
        llvm::SmallString<256> msg;
        info.FormatDiagnostic(msg);
        switch (level) {
            case clang::DiagnosticsEngine::Fatal:
            case clang::DiagnosticsEngine::Error: log += "error: "; break;
            case clang::DiagnosticsEngine::Warning: log += "warning: "; break;
            default: log += "note: "; break;
        }
        log.append(msg.data(), msg.size());
        log += '\n';
    }
};
}

NSString *GenerateC(NSString *source, NSURL *dir) {
    NSURL *input = [dir URLByAppendingPathComponent:@"input.c"];
    NSURL *out = [dir URLByAppendingPathComponent:@"output-c.o"];
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm removeItemAtURL:out error:nullptr];
    NSError *ioError = nil;
    BOOL wrote = [source writeToURL:input atomically:YES encoding:NSUTF8StringEncoding error:&ioError];
    NSString *result = nil;
    std::string diagnostics;
    BOOL success = NO;
    if (!wrote) {
        result = [NSString stringWithFormat:@"FAIL: %@", ioError.localizedDescription];
    } else {
        LLVMInitializeAArch64TargetInfo();
        LLVMInitializeAArch64Target();
        LLVMInitializeAArch64TargetMC();
        LLVMInitializeAArch64AsmPrinter();
        LLVMInitializeAArch64AsmParser();
        {
            // Direct cc1 invocation: no driver executable, subprocess, JIT or SDK.
            clang::CompilerInstance compiler;
            auto invocation = std::make_shared<clang::CompilerInvocation>();
            compiler.setInvocation(invocation);
            compiler.createDiagnostics(new LabDiagnostics(diagnostics), true);
            const char *args[] = {
                "-triple", "arm64-apple-ios16.0", "-emit-obj", "-x", "c",
                "-std=c17", "-ffreestanding", "-nobuiltininc", "-nostdsysteminc",
                "-O0", "-mrelocation-model", "pic", "-pic-level", "2",
                "-ferror-limit", "20", "-o", out.fileSystemRepresentation,
                input.fileSystemRepresentation
            };
            if (compiler.hasDiagnostics() &&
                clang::CompilerInvocation::CreateFromArgs(*invocation, args, compiler.getDiagnostics())) {
                clang::EmitObjAction action;
                success = compiler.ExecuteAction(action) && !compiler.getDiagnostics().hasErrorOccurred();
            }
        }
        NSData *data = success ? [NSData dataWithContentsOfURL:out] : nil;
        struct mach_header_64 h = {};
        if (data.length >= sizeof(h)) [data getBytes:&h length:sizeof(h)];
        BOOL valid = success && h.magic == MH_MAGIC_64 &&
            h.cputype == CPU_TYPE_ARM64 && h.filetype == MH_OBJECT;
        if (valid) {
            result = [NSString stringWithFormat:@"PASS: Clang C17 -> ARM64 Mach-O object, %lu bytes\n%@", (unsigned long)data.length, out.path];
        } else {
            [fm removeItemAtURL:out error:nullptr];
            result = @"FAIL: Clang did not produce a valid ARM64 Mach-O object.";
        }
        if (!diagnostics.empty()) {
            NSString *details = [[NSString alloc] initWithBytes:diagnostics.data() length:diagnostics.size() encoding:NSUTF8StringEncoding];
            if (details) result = [result stringByAppendingFormat:@"\n\n%@", details];
        }
    }
    [result writeToURL:[dir URLByAppendingPathComponent:@"result-c.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nullptr];
    return result;
}
