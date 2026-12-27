#import <Foundation/Foundation.h>
#include "lld/Common/Driver.h"
#include "llvm/Support/raw_ostream.h"
#include <mach-o/loader.h>
#include <mach/machine.h>
#include <string>
#include "llvm/ADT/SmallVector.h"
#include <iterator>

static bool linkerUsable = true;

LLD_HAS_DRIVER(macho)
extern NSString *CompileSource(NSString *, NSURL *, NSInteger, NSString *);

NSString *GenerateLinked(NSString *first, NSString *second, NSURL *dir) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *out = [dir URLByAppendingPathComponent:@"linked.macho"];
    [fm removeItemAtURL:out error:nullptr];
    // Only our own named files are passed to the linker. No shell or subprocess.
    NSString *a = CompileSource(first, dir, 1, @"link-main");
    NSString *b = CompileSource(second, dir, 1, @"link-helper");
    NSString *result = [NSString stringWithFormat:@"%@\n%@", a, b];
    if ([a hasPrefix:@"PASS:"] && [b hasPrefix:@"PASS:"]) {
        if (!linkerUsable) {
            result = [@"FAIL: Restart the app before using LLD again.\n" stringByAppendingString:result];
        } else {
            NSURL *main = [dir URLByAppendingPathComponent:@"link-main.o"];
            NSURL *helper = [dir URLByAppendingPathComponent:@"link-helper.o"];
            const char *args[] = {
                "ld64.lld", "-arch", "arm64", "-platform_version", "ios",
                "16.0", "16.0", "-e", "_main", "-o", out.fileSystemRepresentation,
                main.fileSystemRepresentation, helper.fileSystemRepresentation
            };
            std::string log, errors;
            llvm::raw_string_ostream stdoutOS(log), stderrOS(errors);
            auto status = lld::lldMain(args, stdoutOS, stderrOS,
                                       {{lld::Darwin, &lld::macho::link}});
            linkerUsable = status.canRunAgain;
            stdoutOS.flush(); stderrOS.flush();
            NSData *data = status.retCode == 0 ? [NSData dataWithContentsOfURL:out] : nil;
            struct mach_header_64 h = {};
            if (data.length >= sizeof(h)) [data getBytes:&h length:sizeof(h)];
            bool valid = status.retCode == 0 && h.magic == MH_MAGIC_64 &&
                         h.cputype == CPU_TYPE_ARM64 && h.filetype == MH_EXECUTE;
            if (!valid) [fm removeItemAtURL:out error:nullptr];
            NSString *summary = valid ?
                [NSString stringWithFormat:@"PASS: LLD -> ARM64 MH_EXECUTE, %lu bytes\n%@", (unsigned long)data.length, out.path] :
                [NSString stringWithFormat:@"FAIL: LLD did not produce MH_EXECUTE (exit %d).", status.retCode];
            result = [NSString stringWithFormat:@"%@\n\n%@\n%@", summary, a, b];
            std::string all = log + errors;
            if (!all.empty()) {
                NSString *msg = [[NSString alloc] initWithBytes:all.data() length:all.size() encoding:NSUTF8StringEncoding];
                if (msg) result = [result stringByAppendingFormat:@"\n%@", msg];
            }
            if (!linkerUsable) result = [result stringByAppendingString:@"\nLLD requires an app restart before another link."];
        }
    } else {
        result = [@"FAIL: One or both C sources failed.\n" stringByAppendingString:result];
    }
    [result writeToURL:[dir URLByAppendingPathComponent:@"link-result.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nullptr];
    return result;
}

static NSString *LinkApplicationObjects(NSArray<NSURL *> *objects, NSURL *out, NSURL *sdk, NSArray<NSString *> *extraFrameworks,BOOL objcxx,BOOL swift,NSArray<NSString *> *packageLibraries=nil) {
    if (!linkerUsable) return @"FAIL: Restart the app before using LLD again.";
    [NSFileManager.defaultManager removeItemAtURL:out error:nullptr];
    NSString *frameworks = [sdk.path stringByAppendingPathComponent:@"System/Library/Frameworks"];
    NSString *libs = [sdk.path stringByAppendingPathComponent:@"usr/lib"];
    const char *args[] = {"ld64.lld", "-arch", "arm64", "-platform_version", "ios",
        swift?"17.0":"16.0", swift?"17.0":"16.0", "-e", "_main", "-syslibroot", sdk.fileSystemRepresentation,
        "-o", out.fileSystemRepresentation};
    const char *libraries[] = {"-F", frameworks.fileSystemRepresentation, "-L", libs.fileSystemRepresentation,
        "-framework", "UIKit", "-framework", "Foundation", "-lobjc", "-lSystem"};
    llvm::SmallVector<const char *, 32> allArgs(std::begin(args), std::end(args));
    bool embedded=false;
    for (NSURL *object in objects){
        if([object.pathExtension isEqual:@"dylib"])embedded=true;
        allArgs.push_back(object.fileSystemRepresentation);
    }
    if(embedded){allArgs.push_back("-rpath");allArgs.push_back("@executable_path/Frameworks");}
    // Resolve availability checks and other compiler-generated references on demand.
    NSString *builtins=[NSBundle.mainBundle pathForResource:@"libclang_rt.ios" ofType:@"a" inDirectory:@"ClangResources"];
    if(builtins.length)allArgs.push_back(builtins.fileSystemRepresentation);
    else if(swift)return @"FAIL: Missing ClangResources/libclang_rt.ios.a in ipmlxd.";
    allArgs.append(std::begin(libraries), std::end(libraries));
    if(objcxx)allArgs.push_back("-lc++");
    NSString *swiftLibs=[sdk.path stringByAppendingPathComponent:@"usr/lib/swift"];
    if(swift){allArgs.push_back("-L");allArgs.push_back(swiftLibs.fileSystemRepresentation);allArgs.push_back("-rpath");allArgs.push_back("/usr/lib/swift");allArgs.push_back("-lswiftCore");}
    __attribute__((objc_precise_lifetime)) NSMutableArray<NSString *> *libraryArgs=[NSMutableArray array];
    for(NSString *name in packageLibraries){
        NSString *arg=[@"-l" stringByAppendingString:name];
        [libraryArgs addObject:arg];allArgs.push_back(arg.UTF8String);
    }
    for (NSString *name in extraFrameworks) { allArgs.push_back("-framework"); allArgs.push_back(name.UTF8String); }
    std::string log, errors;
    llvm::raw_string_ostream os(log), es(errors);
    auto status = lld::lldMain(allArgs, os, es, {{lld::Darwin, &lld::macho::link}});
    linkerUsable = status.canRunAgain;
    os.flush(); es.flush();
    NSData *data = status.retCode == 0 ? [NSData dataWithContentsOfURL:out] : nil;
    struct mach_header_64 h = {};
    if (data.length >= sizeof(h)) [data getBytes:&h length:sizeof(h)];
    bool valid = status.retCode == 0 && h.magic == MH_MAGIC_64 &&
                 h.cputype == CPU_TYPE_ARM64 && h.filetype == MH_EXECUTE;
    if (!valid) [NSFileManager.defaultManager removeItemAtURL:out error:nullptr];
    NSString *summary = valid ? [NSString stringWithFormat:@"PASS: %@ Mach-O, %lu bytes", swift?@"Swift":@"UIKit",(unsigned long)data.length] :
        [NSString stringWithFormat:@"FAIL: %@ link (exit %d).", swift?@"Swift":@"UIKit",status.retCode];
    std::string all = log + errors;
    if (!all.empty()) {
        NSString *msg = [[NSString alloc] initWithBytes:all.data() length:all.size() encoding:NSUTF8StringEncoding];
        if (msg) summary = [summary stringByAppendingFormat:@"\n%@", msg];
    }
    return summary;
}

NSString *LinkUIKitProjectObjects(NSArray<NSURL *> *objects,NSURL *out,NSURL *sdk,NSArray<NSString *> *extraFrameworks,BOOL objcxx){return LinkApplicationObjects(objects,out,sdk,extraFrameworks,objcxx,NO);}
NSString *LinkSwiftObjects(NSArray<NSURL *> *objects,NSURL *out,NSURL *sdk,NSArray<NSString *> *extraFrameworks,BOOL objcxx,NSArray<NSString *> *packageLibraries){return LinkApplicationObjects(objects,out,sdk,extraFrameworks,objcxx,YES,packageLibraries);}
NSString *LinkUIKitWithFrameworks(NSArray<NSURL *> *objects,NSURL *out,NSURL *sdk,NSArray<NSString *> *extraFrameworks){return LinkUIKitProjectObjects(objects,out,sdk,extraFrameworks,NO);}
NSString *LinkUIKitObjects(NSArray<NSURL *> *objects, NSURL *out, NSURL *sdk) { return LinkUIKitWithFrameworks(objects,out,sdk,@[]); }

NSString *LinkUIKitApp(NSURL *object, NSURL *out, NSURL *sdk) { return LinkUIKitObjects(@[object],out,sdk); }
