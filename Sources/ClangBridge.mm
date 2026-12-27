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
#include "clang/AST/ASTConsumer.h"
#include "clang/AST/ASTContext.h"
#include "clang/AST/Decl.h"
#include "clang/AST/DeclObjC.h"
#include "clang/AST/RecursiveASTVisitor.h"
#include "clang/AST/Expr.h"
#include <mutex>
#include <algorithm>
#include <vector>
#include "clang/Lex/Lexer.h"
#include "clang/Sema/CodeCompleteConsumer.h"
#include "clang/Sema/Sema.h"
#include "clang/Frontend/FrontendOptions.h"
#include "llvm/Support/Casting.h"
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
static NSString *LabString(llvm::StringRef value) {
    return [[NSString alloc] initWithBytes:value.data() length:value.size() encoding:NSUTF8StringEncoding] ?: @"";
}
class LabCompletion final : public clang::CodeCompleteConsumer {
    clang::CodeCompletionTUInfo info{std::make_shared<clang::GlobalCodeCompletionAllocator>()};
    __strong NSMutableArray *rows;__strong NSString *prefix;
public:
    LabCompletion(const clang::CodeCompleteOptions &options, NSMutableArray *out,NSString *filter):CodeCompleteConsumer(options),rows(out),prefix(filter){}
    clang::CodeCompletionAllocator &getAllocator() override{return info.getAllocator();}
    clang::CodeCompletionTUInfo &getCodeCompletionTUInfo() override{return info;}
    void ProcessCodeCompleteResults(clang::Sema &S, clang::CodeCompletionContext context, clang::CodeCompletionResult *results,unsigned count) override{
        for(unsigned i=0;i<count && rows.count<400;i++){
            auto *str=results[i].CreateCodeCompletionString(S,context,getAllocator(),info,true);
            if(!str || !str->getTypedText())continue;
            NSString *word=LabString(str->getTypedText());if(!word.length || (prefix.length && ![word hasPrefix:prefix]))continue;
            NSMutableString *call=[NSMutableString string];NSString *resultType=@"";
            for(const auto &chunk:*str){
                if(chunk.Kind==clang::CodeCompletionString::CK_ResultType){resultType=LabString(chunk.Text);continue;}
                if(chunk.Kind==clang::CodeCompletionString::CK_Informative || chunk.Kind==clang::CodeCompletionString::CK_Optional)continue;
                if(chunk.Text)[call appendString:LabString(chunk.Text)];
            }
            NSString *signature=resultType.length?[NSString stringWithFormat:@"%@ — %@",call.length?call:word,resultType]:(call.length?call:word);
            NSString *doc=str->getBriefComment()?LabString(str->getBriefComment()):@"";
            [rows addObject:@{@"word":word,@"signature":signature,@"documentation":doc,@"priority":@(results[i].Priority)}];
        }
    }
};
class LabIndexConsumer final : public clang::ASTConsumer {
    __strong NSMutableArray *rows;
    __strong NSString *root;
    void walk(clang::DeclContext *dc,clang::ASTContext &ctx){
        auto &sm=ctx.getSourceManager();
        for(auto *d:dc->decls()){
            if(rows.count>=1800)return;
            if(d->isImplicit() || !d->getLocation().isValid())continue;
            auto loc=sm.getSpellingLoc(d->getLocation());
            if(!loc.isFileID())continue;
            NSString *path=LabString(sm.getFilename(loc));
            if(![path hasPrefix:root])continue;
            if(auto *named=llvm::dyn_cast<clang::NamedDecl>(d)){
                NSString *name=LabString(named->getNameAsString());
                if(name.length)[rows addObject:@{@"name":name,@"kind":LabString(d->getDeclKindName()),@"file":path.lastPathComponent,@"line":@(sm.getSpellingLineNumber(loc)),@"column":@(sm.getSpellingColumnNumber(loc))}];
            }
            if(auto *child=llvm::dyn_cast<clang::DeclContext>(d))if(!llvm::isa<clang::FunctionDecl>(d) && !llvm::isa<clang::ObjCMethodDecl>(d))walk(child,ctx);
        }
    }
public:
    LabIndexConsumer(NSMutableArray *out,NSString *dir):rows(out),root([dir stringByAppendingString:@"/"]){}
    void HandleTranslationUnit(clang::ASTContext &ctx) override{walk(ctx.getTranslationUnitDecl(),ctx);}
};
class LabIndexAction final : public clang::ASTFrontendAction {
    __strong NSMutableArray *rows;__strong NSString *root;
public:
    LabIndexAction(NSMutableArray *out,NSString *dir):rows(out),root(dir){}
    std::unique_ptr<clang::ASTConsumer> CreateASTConsumer(clang::CompilerInstance &,llvm::StringRef) override{return std::make_unique<LabIndexConsumer>(rows,root);}
};
// Only rename local automatic variables in the active .m translation unit.
// Refuse macros and non-local declarations rather than doing a text replacement.
class LabRenameVisitor final : public clang::RecursiveASTVisitor<LabRenameVisitor> {
    clang::ASTContext &ctx;
    unsigned cursor;
    struct Occurrence{const clang::VarDecl *decl;unsigned offset,length;};
    std::vector<Occurrence> occurrences;
    std::vector<const clang::VarDecl *> unsafe;
    const clang::VarDecl *selected=nullptr;
    void add(const clang::VarDecl *v,clang::SourceLocation loc){
        if(!v || !v->isLocalVarDecl() || !v->hasLocalStorage() || !loc.isValid())return;
        v=v->getCanonicalDecl();auto &sm=ctx.getSourceManager();
        if(loc.isMacroID()){unsafe.push_back(v);return;}
        if(!sm.isWrittenInMainFile(loc))return;
        auto end=clang::Lexer::getLocForEndOfToken(loc,0,sm,ctx.getLangOpts());
        if(!end.isValid() || sm.getFileID(loc)!=sm.getFileID(end))return;
        unsigned offset=sm.getFileOffset(loc),last=sm.getFileOffset(end);
        if(last<=offset)return;
        occurrences.push_back({v,offset,last-offset});
        if(cursor>=offset && cursor<last)selected=v;
    }
public:
    LabRenameVisitor(clang::ASTContext &c,unsigned pos):ctx(c),cursor(pos){}
    bool VisitVarDecl(clang::VarDecl *d){add(d,d->getLocation());return true;}
    bool VisitDeclRefExpr(clang::DeclRefExpr *e){add(llvm::dyn_cast<clang::VarDecl>(e->getDecl()),e->getLocation());return true;}
    void collect(NSMutableArray *out){
        if(!selected || std::find(unsafe.begin(),unsafe.end(),selected)!=unsafe.end())return;
        NSString *name=LabString(selected->getName());
        if(!name.length)return;
        for(const auto &o:occurrences)if(o.decl==selected)[out addObject:@{@"offset":@(o.offset),@"length":@(o.length),@"name":name}];
    }
};
class LabRenameConsumer final : public clang::ASTConsumer {
    unsigned cursor;__strong NSMutableArray *rows;
public:
    LabRenameConsumer(unsigned pos,NSMutableArray *out):cursor(pos),rows(out){}
    void HandleTranslationUnit(clang::ASTContext &ctx) override{
        if(ctx.getDiagnostics().hasErrorOccurred())return;
        LabRenameVisitor visitor(ctx,cursor);visitor.TraverseDecl(ctx.getTranslationUnitDecl());visitor.collect(rows);
    }
};
class LabRenameAction final : public clang::ASTFrontendAction {
    unsigned cursor;__strong NSMutableArray *rows;
public:
    LabRenameAction(unsigned pos,NSMutableArray *out):cursor(pos),rows(out){}
    std::unique_ptr<clang::ASTConsumer> CreateASTConsumer(clang::CompilerInstance &,llvm::StringRef) override{return std::make_unique<LabRenameConsumer>(cursor,rows);}
};
class LabDiagnostics final : public clang::DiagnosticConsumer {
    std::string &log;
    __strong NSMutableArray *fixes;
    __strong NSString *root;
    const clang::LangOptions *lang=nullptr;
public:
    explicit LabDiagnostics(std::string &out,NSMutableArray *hints,NSString *dir) : log(out),fixes(hints),root([dir stringByAppendingString:@"/"]) {}
    void BeginSourceFile(const clang::LangOptions &opts,const clang::Preprocessor *) override{lang=&opts;}
    void EndSourceFile() override{lang=nullptr;}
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
        if(fixes && lang && info.hasSourceManager()){
            auto &sm=info.getSourceManager();
            for(const auto &hint:info.getFixItHints()){
                if(fixes.count>=200 || hint.InsertFromRange.isValid())continue;
                auto range=clang::Lexer::makeFileCharRange(hint.RemoveRange,sm,*lang);
                if(hint.RemoveRange.getBegin().isMacroID() || hint.RemoveRange.getEnd().isMacroID() || range.isInvalid() || range.getBegin().isMacroID() || range.getEnd().isMacroID())continue;
                auto b=range.getBegin(),e=range.getEnd();
                if(sm.getFileID(b)!=sm.getFileID(e))continue;
                NSString *path=LabString(sm.getFilename(b));if(![path hasPrefix:root])continue;
                unsigned begin=sm.getFileOffset(b),end=sm.getFileOffset(e);if(end<begin)continue;
                [fixes addObject:@{@"file":path.lastPathComponent,@"offset":@(begin),@"length":@(end-begin),@"text":LabString(hint.CodeToInsert),@"message":LabString(msg.str())}];
            }
        }
    }
};
}

static NSString *CompileInternal(NSString *source, NSURL *dir, NSInteger language, NSString *stem, NSURL *sdk, BOOL release, BOOL syntaxOnly, NSDictionary *options, NSMutableArray *fixes, NSMutableArray *index, NSDictionary *completion, NSMutableArray *suggestions, NSArray<NSString *> *includes=nil) {
    static std::mutex compilerMutex;std::lock_guard<std::mutex> guard(compilerMutex);
    BOOL objc = language == 5 || language == 8;
    BOOL objcxx = language == 8;
    BOOL cpp = language == 2 || language == 3 || objcxx;
    NSString *standardOption=objcxx?(options[@"cppStandard"] ?: @"c++17"):objc?(options[@"cStandard"] ?: @"gnu17"):nil;
    NSString *standardArg=standardOption?[ @"-std=" stringByAppendingString:standardOption]:nil;
    const char *standard = standardArg?standardArg.UTF8String:language == 3 ? "-std=c++20" : cpp ? "-std=c++17" : "-std=c17";
    NSString *label = objcxx ? @"Objective-C++" : objc ? @"Objective-C" : language == 3 ? @"C++20" : cpp ? @"C++17" : @"C17";
    NSURL *input = includes?[dir URLByAppendingPathComponent:stem]:[dir URLByAppendingPathComponent:[stem stringByAppendingString:objcxx ? @".mm" : objc ? @".m" : cpp ? @".cpp" : @".c"]];
    NSURL *out = [dir URLByAppendingPathComponent:[stem stringByAppendingString:objcxx && !includes ? @".mm.o" : @".o"]];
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
            compiler.createDiagnostics(new LabDiagnostics(diagnostics,fixes,dir.path), true);
            const char *baseArgs[] = {
                "-triple", "arm64-apple-ios16.0", syntaxOnly ? "-fsyntax-only" : "-emit-obj", "-x", objcxx ? "objective-c++" : objc ? "objective-c" : cpp ? "c++" : "c",
                standard,
                release ? "-O2" : "-O0", "-mrelocation-model", "pic", "-pic-level", "2",
                "-ferror-limit", "20"
            };
            llvm::SmallVector<const char *, 24> args(std::begin(baseArgs), std::end(baseArgs));
            if(!syntaxOnly){args.push_back("-o");args.push_back(out.fileSystemRepresentation);}
            if (!syntaxOnly && !release && sdk && objc) args.push_back("-debug-info-kind=standalone");
            if(objc && sdk){
                if(![options[@"warnings"] isEqual:@"Default"]){args.push_back("-Wall");args.push_back("-Wextra");}
                if([options[@"warnings"] isEqual:@"Errors"])args.push_back("-Werror");
                args.push_back("-Wno-system-headers");
            }
            // cc1 exceptions are disabled by default; -fno-exceptions is a driver-only flag.
            if (cpp && !objcxx && !includes) args.push_back("-fno-rtti");
            NSString *resource = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"ClangResources"];
            NSString *builtins = [resource stringByAppendingPathComponent:@"include"];
            NSString *headers = [sdk.path stringByAppendingPathComponent:@"usr/include"];
            NSString *frameworks = [sdk.path stringByAppendingPathComponent:@"System/Library/Frameworks"];
            NSString *cxx=[sdk.path stringByAppendingPathComponent:@"usr/include/c++/v1"];
            if (sdk && objc) {
                // libc++ provides wrapper headers (stddef.h, errno.h, etc.).
                // Search these BEFORE Clang builtin and SDK C headers.
                if(objcxx){args.push_back("-internal-isystem");args.push_back(cxx.fileSystemRepresentation);}
                const char *extra[] = {"-fobjc-runtime=ios-16.0.0", "-fblocks",
                    "-fgnuc-version=4.2.1", "-target-abi", "darwinpcs", "-target-cpu", "apple-a7",
                    "-fobjc-exceptions", "-fexceptions", "-fencode-extended-block-signature",
                    "-isysroot", sdk.fileSystemRepresentation, "-resource-dir", resource.fileSystemRepresentation,
                    "-internal-isystem", builtins.fileSystemRepresentation, "-internal-externc-isystem", headers.fileSystemRepresentation,
                    "-iframework", frameworks.fileSystemRepresentation, "-nostdsysteminc", "-nobuiltininc"};
                args.append(std::begin(extra), std::end(extra));
                if(![options[@"arc"] isEqual:@NO])args.push_back("-fobjc-arc");
                if(objcxx){
                    args.push_back("-fcxx-exceptions");
                }
                for(NSString *define in options[@"defines"]){args.push_back("-D");args.push_back(define.UTF8String);}
            } else if(sdk && includes){
                if(cpp){
                    args.push_back("-internal-isystem");args.push_back(cxx.fileSystemRepresentation);
                    args.push_back("-fexceptions");args.push_back("-fcxx-exceptions");
                }
                const char *nativeArgs[]={"-fblocks","-fgnuc-version=4.2.1","-isysroot",sdk.fileSystemRepresentation,
                    "-resource-dir",resource.fileSystemRepresentation,"-internal-isystem",builtins.fileSystemRepresentation,
                    "-internal-externc-isystem",headers.fileSystemRepresentation,"-iframework",frameworks.fileSystemRepresentation,
                    "-nostdsysteminc","-nobuiltininc"};
                args.append(std::begin(nativeArgs),std::end(nativeArgs));
                for(NSString *define in options[@"defines"]){args.push_back("-D");args.push_back(define.UTF8String);}
            } else {
                args.push_back("-ffreestanding");
                args.push_back("-nobuiltininc");
                args.push_back("-nostdsysteminc");
            }
            for(NSString *path in includes){args.push_back("-I");args.push_back(path.fileSystemRepresentation);}
            NSString *at=completion && !completion[@"rename"]?[NSString stringWithFormat:@"%@:%@:%@",input.path,completion[@"line"],completion[@"column"]]:nil;
            if(at){args.push_back("-code-completion-at");args.push_back(at.UTF8String);args.push_back("-code-completion-brief-comments");}
            args.push_back(input.fileSystemRepresentation);
            if (compiler.hasDiagnostics() &&
                clang::CompilerInvocation::CreateFromArgs(*invocation, args, compiler.getDiagnostics())) {
                // Rebuild diagnostics using the parsed invocation (including -Werror).
                compiler.createDiagnostics(new LabDiagnostics(diagnostics,fixes,dir.path), true);
                if(completion[@"rename"]){LabRenameAction action([completion[@"offset"] unsignedIntValue],suggestions);success=compiler.ExecuteAction(action) && !compiler.getDiagnostics().hasErrorOccurred();}
                else if(at){compiler.setCodeCompletionConsumer(new LabCompletion(invocation->getFrontendOpts().CodeCompleteOpts,suggestions,completion[@"prefix"]));clang::SyntaxOnlyAction action;success=compiler.ExecuteAction(action);}
                else if(index){LabIndexAction action(index,dir.path);success=compiler.ExecuteAction(action) && !compiler.getDiagnostics().hasErrorOccurred();}
                else if(syntaxOnly){clang::SyntaxOnlyAction action;success=compiler.ExecuteAction(action) && !compiler.getDiagnostics().hasErrorOccurred();}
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
    return CompileInternal(source,dir,language,stem,sdk,release,NO,nil,nil,nil,nil,nil);
}
NSString *CheckObjectiveCSource(NSString *source, NSURL *dir, NSString *stem, NSURL *sdk) {
    return CompileInternal(source,dir,5,stem,sdk,NO,YES,nil,nil,nil,nil,nil);
}

NSString *CompileProjectUnit(NSString *source,NSURL *dir,NSString *name,NSURL *sdk,BOOL release,BOOL syntaxOnly,NSDictionary *options,NSMutableArray *fixes,NSMutableArray *index,NSDictionary *completion,NSMutableArray *suggestions){
    return CompileInternal(source,dir,[name.pathExtension isEqual:@"mm"]?8:5,name.stringByDeletingPathExtension,sdk,release,syntaxOnly,options,fixes,index,completion,suggestions);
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

NSString *CompilePackageUnit(NSString *body,NSURL *dir,NSString *file,NSURL *sdk,BOOL release,BOOL check,NSArray *includes,NSArray *defines){
    NSString *ext=file.pathExtension;
    NSInteger language=[ext isEqual:@"m"]?5:[ext isEqual:@"mm"]?8:[ext isEqual:@"c"]?1:2;
    return CompileInternal(body,dir,language,file,sdk,release,check,@{@"defines":defines},nil,nil,nil,nil,includes);
}
