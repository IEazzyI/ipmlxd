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

NSString *LinkUIKitProjectObjects(NSArray<NSURL *> *objects, NSURL *out, NSURL *sdk, NSArray<NSString *> *extraFrameworks,BOOL objcxx) {
    if (!linkerUsable) return @"FAIL: Restart the app before using LLD again.";
    [NSFileManager.defaultManager removeItemAtURL:out error:nullptr];
    NSString *frameworks = [sdk.path stringByAppendingPathComponent:@"System/Library/Frameworks"];
    NSString *libs = [sdk.path stringByAppendingPathComponent:@"usr/lib"];
    const char *args[] = {"ld64.lld", "-arch", "arm64", "-platform_version", "ios",
        "16.0", "16.0", "-e", "_main", "-syslibroot", sdk.fileSystemRepresentation,
        "-o", out.fileSystemRepresentation};
    const char *libraries[] = {"-F", frameworks.fileSystemRepresentation, "-L", libs.fileSystemRepresentation,
        "-framework", "UIKit", "-framework", "Foundation", "-lobjc", "-lSystem"};
    llvm::SmallVector<const char *, 32> allArgs(std::begin(args), std::end(args));
    for (NSURL *object in objects) allArgs.push_back(object.fileSystemRepresentation);
    allArgs.append(std::begin(libraries), std::end(libraries));
    if(objcxx)allArgs.push_back("-lc++");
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
    NSString *summary = valid ? [NSString stringWithFormat:@"PASS: UIKit Mach-O, %lu bytes", (unsigned long)data.length] :
        [NSString stringWithFormat:@"FAIL: UIKit link (exit %d).", status.retCode];
    std::string all = log + errors;
    if (!all.empty()) {
        NSString *msg = [[NSString alloc] initWithBytes:all.data() length:all.size() encoding:NSUTF8StringEncoding];
        if (msg) summary = [summary stringByAppendingFormat:@"\n%@", msg];
    }
    return summary;
}

NSString *LinkUIKitWithFrameworks(NSArray<NSURL *> *objects,NSURL *out,NSURL *sdk,NSArray<NSString *> *extraFrameworks){return LinkUIKitProjectObjects(objects,out,sdk,extraFrameworks,NO);}
NSString *LinkUIKitObjects(NSArray<NSURL *> *objects, NSURL *out, NSURL *sdk) { return LinkUIKitWithFrameworks(objects,out,sdk,@[]); }

NSString *LinkUIKitApp(NSURL *object, NSURL *out, NSURL *sdk) { return LinkUIKitObjects(@[object],out,sdk); }
