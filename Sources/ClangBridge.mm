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
#include "clang/Basic/SourceManager.h"
#include "clang/CodeGen/CodeGenAction.h"
#include "clang/Frontend/CompilerInstance.h"
#include "clang/Frontend/CompilerInvocation.h"
#include "clang/Frontend/FrontendActions.h"
#include "clang/Format/Format.h"
#include "clang/Tooling/Core/Replacement.h"
#include "llvm/Support/Error.h"
#include "llvm/ADT/SmallString.h"
#include "llvm/ADT/SmallVector.h"
#include <iterator>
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
        if (info.hasSourceManager() && info.getLocation().isValid()) {
            clang::PresumedLoc loc = info.getSourceManager().getPresumedLoc(info.getLocation());
            if (loc.isValid()) {
                log += loc.getFilename();
                log += ":" + std::to_string(loc.getLine()) + ":" + std::to_string(loc.getColumn()) + ": ";
            }
        }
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

static NSString *CompileInternal(NSString *source, NSURL *dir, NSInteger language, NSString *stem, NSURL *sdk, BOOL release, BOOL syntaxOnly) {
    BOOL objc = language == 5;
    BOOL cpp = language == 2 || language == 3;
    const char *standard = objc ? "-std=gnu17" : language == 3 ? "-std=c++20" : cpp ? "-std=c++17" : "-std=c17";
    NSString *label = objc ? @"Objective-C" : language == 3 ? @"C++20" : cpp ? @"C++17" : @"C17";
    NSURL *input = [dir URLByAppendingPathComponent:[stem stringByAppendingString:objc ? @".m" : cpp ? @".cpp" : @".c"]];
    NSURL *out = [dir URLByAppendingPathComponent:[stem stringByAppendingString:@".o"]];
    NSFileManager *fm = NSFileManager.defaultManager;
    if(!syntaxOnly)[fm removeItemAtURL:out error:nullptr];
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
            // Direct cc1 invocation: no driver executable, subprocess or JIT.
            clang::CompilerInstance compiler;
            auto invocation = std::make_shared<clang::CompilerInvocation>();
            compiler.setInvocation(invocation);
            compiler.createDiagnostics(new LabDiagnostics(diagnostics), true);
            const char *baseArgs[] = {
                "-triple", "arm64-apple-ios16.0", syntaxOnly ? "-fsyntax-only" : "-emit-obj", "-x", objc ? "objective-c" : cpp ? "c++" : "c",
                standard,
                release ? "-O2" : "-O0", "-mrelocation-model", "pic", "-pic-level", "2",
                "-ferror-limit", "20"
            };
            llvm::SmallVector<const char *, 24> args(std::begin(baseArgs), std::end(baseArgs));
            if(!syntaxOnly){args.push_back("-o");args.push_back(out.fileSystemRepresentation);}
            if (!syntaxOnly && !release && sdk && objc) args.push_back("-debug-info-kind=standalone");
            if(objc && sdk){args.push_back("-Wall");args.push_back("-Wextra");}
            // cc1 exceptions are disabled by default; -fno-exceptions is a driver-only flag.
            if (cpp) args.push_back("-fno-rtti");
            NSString *resource = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"ClangResources"];
            NSString *builtins = [resource stringByAppendingPathComponent:@"include"];
            NSString *headers = [sdk.path stringByAppendingPathComponent:@"usr/include"];
            NSString *frameworks = [sdk.path stringByAppendingPathComponent:@"System/Library/Frameworks"];
            if (sdk && objc) {
                const char *extra[] = {"-fobjc-runtime=ios-16.0.0", "-fobjc-arc", "-fblocks",
                    "-fgnuc-version=4.2.1", "-target-abi", "darwinpcs", "-target-cpu", "apple-a7",
                    "-fobjc-exceptions", "-fexceptions", "-fencode-extended-block-signature",
                    "-isysroot", sdk.fileSystemRepresentation, "-resource-dir", resource.fileSystemRepresentation,
                    "-internal-isystem", builtins.fileSystemRepresentation, "-internal-externc-isystem", headers.fileSystemRepresentation,
                    "-F", frameworks.fileSystemRepresentation, "-nostdsysteminc", "-nobuiltininc"};
                args.append(std::begin(extra), std::end(extra));
            } else {
                args.push_back("-ffreestanding");
                args.push_back("-nobuiltininc");
                args.push_back("-nostdsysteminc");
            }
            args.push_back(input.fileSystemRepresentation);
            if (compiler.hasDiagnostics() &&
                clang::CompilerInvocation::CreateFromArgs(*invocation, args, compiler.getDiagnostics())) {
                if(syntaxOnly){clang::SyntaxOnlyAction action;success=compiler.ExecuteAction(action) && !compiler.getDiagnostics().hasErrorOccurred();}
                else {clang::EmitObjAction action;success=compiler.ExecuteAction(action) && !compiler.getDiagnostics().hasErrorOccurred();}
            }
        }
        if(syntaxOnly){result=success?@"PASS: Objective-C syntax and semantic check.":@"FAIL: Objective-C syntax or semantic errors.";}
        else {
        NSData *data = success ? [NSData dataWithContentsOfURL:out] : nil;
        struct mach_header_64 h = {};
        if (data.length >= sizeof(h)) [data getBytes:&h length:sizeof(h)];
        BOOL valid = success && h.magic == MH_MAGIC_64 &&
            h.cputype == CPU_TYPE_ARM64 && h.filetype == MH_OBJECT;
        if (valid) {
            result = [NSString stringWithFormat:@"PASS: Clang %@ -> ARM64 Mach-O object, %lu bytes\n%@", label, (unsigned long)data.length, out.path];
        } else {
            [fm removeItemAtURL:out error:nullptr];
            result = @"FAIL: Clang did not produce a valid ARM64 Mach-O object.";
        }
        }
        if (!diagnostics.empty()) {
            NSString *details = [[NSString alloc] initWithBytes:diagnostics.data() length:diagnostics.size() encoding:NSUTF8StringEncoding];
            if (details) result = [result stringByAppendingFormat:@"\n\n%@", details];
        }
    }
    [result writeToURL:[dir URLByAppendingPathComponent:[stem stringByAppendingString:@".txt"]] atomically:YES encoding:NSUTF8StringEncoding error:nullptr];
    return result;
}

NSString *CompileWithOptions(NSString *source, NSURL *dir, NSInteger language, NSString *stem, NSURL *sdk, BOOL release) {
    return CompileInternal(source,dir,language,stem,sdk,release,NO);
}
NSString *CheckObjectiveCSource(NSString *source, NSURL *dir, NSString *stem, NSURL *sdk) {
    return CompileInternal(source,dir,5,stem,sdk,NO,YES);
}

NSString *CompileWithSDK(NSString *source, NSURL *dir, NSInteger language, NSString *stem, NSURL *sdk) {
    return CompileWithOptions(source,dir,language,stem,sdk,NO);
}

NSString *CompileSource(NSString *source, NSURL *dir, NSInteger language, NSString *stem) {
    return CompileWithSDK(source, dir, language, stem, nil);
}

NSString *FormatNativeSourceRange(NSString *source, BOOL objc, NSRange selected) {
    NSData *bytes=[source dataUsingEncoding:NSUTF8StringEncoding];
    if (!bytes.length || bytes.length>2*1024*1024) return source;
    llvm::StringRef input((const char *)bytes.bytes,bytes.length);
    auto style=clang::format::getLLVMStyle(objc ? clang::format::FormatStyle::LK_ObjC : clang::format::FormatStyle::LK_Cpp);
    style.SortIncludes=clang::format::FormatStyle::SI_Never;
    style.IndentWidth=4;
    style.ContinuationIndentWidth=4;
    style.ColumnLimit=100;
    style.BreakAfterReturnType=clang::format::FormatStyle::RTBS_None;
    style.AllowShortFunctionsOnASingleLine=clang::format::FormatStyle::SFS_None;
    style.AllowShortBlocksOnASingleLine=clang::format::FormatStyle::SBS_Never;
    if(selected.location>source.length || selected.length>source.length-selected.location)return source;
    NSUInteger offset=[[source substringToIndex:selected.location] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    NSUInteger length=[[source substringWithRange:selected] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    if(offset>input.size() || length>input.size()-offset)return source;
    auto replacements=clang::format::reformat(style,input,{clang::tooling::Range((unsigned)offset,(unsigned)length)},objc ? "file.m" : "file.cpp");
    auto result=clang::tooling::applyAllReplacements(input,replacements);
    if (!result) { llvm::consumeError(result.takeError()); return nil; }
    return [[NSString alloc] initWithBytes:result->data() length:result->size() encoding:NSUTF8StringEncoding];
}

NSString *FormatNativeSource(NSString *source, BOOL objc) {
    return FormatNativeSourceRange(source,objc,NSMakeRange(0,source.length));
}
