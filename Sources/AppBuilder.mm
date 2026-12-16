#import <Foundation/Foundation.h>
#include <zlib.h>
#include <stdint.h>
extern NSString *CompileWithSDK(NSString *, NSURL *, NSInteger, NSString *, NSURL *);
extern NSString *LinkUIKitObjects(NSArray<NSURL *> *, NSURL *, NSURL *);

BOOL SDKIsValid(NSURL *sdk) {
    if (!sdk) return NO;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray *required = @[@"usr/include", @"usr/lib/libSystem.tbd",
        @"System/Library/Frameworks/UIKit.framework/Headers/UIKit.h",
        @"System/Library/Frameworks/Foundation.framework/Headers/Foundation.h"];
    for (NSString *p in required)
        if (![fm fileExistsAtPath:[sdk.path stringByAppendingPathComponent:p]]) return NO;
    // Reject simulator SDKs when their metadata is present.
    NSData *meta = [NSData dataWithContentsOfURL:[sdk URLByAppendingPathComponent:@"SDKSettings.json"]];
    if (meta) {
        id obj = [NSJSONSerialization JSONObjectWithData:meta options:0 error:nullptr];
        if ([obj isKindOfClass:NSDictionary.class]) {
            NSString *canonical = obj[@"CanonicalName"];
            if ([canonical isKindOfClass:NSString.class] && ![canonical hasPrefix:@"iphoneos"]) return NO;
        }
    }
    return YES;
}

static void U16(NSMutableData *d, uint16_t n) {
    uint8_t b[] = {(uint8_t)n, (uint8_t)(n >> 8)};
    [d appendBytes:b length:2];
}
static void U32(NSMutableData *d, uint32_t n) {
    U16(d, (uint16_t)n); U16(d, (uint16_t)(n >> 16));
}
// ZIP32 stored entries, UTF-8 paths, executable Unix mode. Only two known files.
static BOOL WriteIPA(NSURL *ipa, NSURL *app, NSError **error) {
    NSMutableData *zip = [NSMutableData data], *central = [NSMutableData data];
    NSArray<NSString *> *files = @[@"Demo", @"Info.plist"];
    for (NSString *name in files) {
        NSData *body = [NSData dataWithContentsOfURL:[app URLByAppendingPathComponent:name] options:0 error:error];
        if (!body || body.length > 64 * 1024 * 1024) return NO;
        NSData *path = [[@"Payload/Demo.app/" stringByAppendingString:name] dataUsingEncoding:NSUTF8StringEncoding];
        uint32_t size = (uint32_t)body.length, offset = (uint32_t)zip.length;
        uint32_t crc = (uint32_t)crc32(0, (const Bytef *)body.bytes, (uInt)size);
        uint16_t flags = 0x800, date = 0x21;
        U32(zip, 0x04034b50); U16(zip, 20); U16(zip, flags); U16(zip, 0);
        U16(zip, 0); U16(zip, date); U32(zip, crc); U32(zip, size); U32(zip, size);
        U16(zip, (uint16_t)path.length); U16(zip, 0);
        [zip appendData:path]; [zip appendData:body];
        U32(central, 0x02014b50); U16(central, 0x0314); U16(central, 20);
        U16(central, flags); U16(central, 0); U16(central, 0); U16(central, date);
        U32(central, crc); U32(central, size); U32(central, size);
        U16(central, (uint16_t)path.length); U16(central, 0); U16(central, 0);
        U16(central, 0); U16(central, 0);
        U32(central, (uint32_t)([name isEqualToString:@"Demo"] ? 0100755 : 0100644) << 16);
        U32(central, offset); [central appendData:path];
    }
    uint32_t offset = (uint32_t)zip.length, size = (uint32_t)central.length;
    [zip appendData:central]; U32(zip, 0x06054b50); U16(zip, 0); U16(zip, 0);
    U16(zip, 2); U16(zip, 2); U32(zip, size); U32(zip, offset); U16(zip, 0);
    return [zip writeToURL:ipa options:NSDataWritingAtomic error:error];
}

NSDictionary *DefaultProjectSettings(void) {
    return @{@"name":@"ipmlxd Demo", @"identifier":@"com.ipmlxd.generated.demo", @"version":@"1.0", @"build":@"1"};
}
BOOL ProjectSettingsValid(NSDictionary *settings) {
    for (NSString *key in @[@"name",@"identifier",@"version",@"build"]) {
        id v=settings[key]; if (![v isKindOfClass:NSString.class] || ![v length] || [v length]>120) return NO;
    }
    NSDictionary *patterns=@{@"identifier":@"^[A-Za-z0-9-]+(\\\\.[A-Za-z0-9-]+)+$", @"version":@"^[0-9]+(\\\\.[0-9]+){0,2}$", @"build":@"^[0-9]+(\\\\.[0-9]+){0,2}$"};
    for (NSString *key in patterns)
        if ([settings[key] rangeOfString:patterns[key] options:NSRegularExpressionSearch].location==NSNotFound) return NO;
    return YES;
}
BOOL ProjectFileNameValid(NSString *name) {
    if (name.length>80 || [name rangeOfString:@"^[A-Za-z_][A-Za-z0-9_-]*\\\\.(m|h)$" options:NSRegularExpressionSearch].location==NSNotFound) return NO;
    return YES;
}
NSString *BuildProjectIPA(NSDictionary<NSString *,NSString *> *sources, NSDictionary *settings, NSURL *dir, NSURL *sdk) {
    if (!ProjectSettingsValid(settings)) return @"FAIL: Invalid project settings.";
    if (!sources.count || sources.count>100) return @"FAIL: Project must contain 1-100 files.";
    if (!SDKIsValid(sdk)) return @"FAIL: Import a device iPhoneOS.sdk folder first.";
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *ipa = [dir URLByAppendingPathComponent:@"Demo-unsigned.ipa"];
    [fm removeItemAtURL:ipa error:nullptr];
    NSURL *work = [dir URLByAppendingPathComponent:@"UIKitBuild" isDirectory:YES];
    [fm removeItemAtURL:work error:nullptr];
    NSURL *app = [work URLByAppendingPathComponent:@"Payload/Demo.app" isDirectory:YES];
    NSError *err = nil;
    if (![fm createDirectoryAtURL:app withIntermediateDirectories:YES attributes:nil error:&err])
        return [NSString stringWithFormat:@"FAIL: %@", err.localizedDescription];
    NSArray<NSString *> *names = [[sources allKeys] sortedArrayUsingSelector:@selector(compare:)];
    NSMutableSet *seen=[NSMutableSet set];
    NSMutableArray<NSURL *> *objects=[NSMutableArray array];
    NSMutableString *compiled=[NSMutableString string];
    for (NSString *name in names) {
        if (!ProjectFileNameValid(name) || [seen containsObject:name.lowercaseString]) return @"FAIL: Invalid or duplicate source filename.";
        [seen addObject:name.lowercaseString];
        if ([sources[name] length]>2*1024*1024) return @"FAIL: Source file too large.";
        if (![sources[name] writeToURL:[work URLByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:&err])
            return [NSString stringWithFormat:@"FAIL: %@",err.localizedDescription];
    }
    for (NSString *name in names) {
        if (![name.pathExtension isEqualToString:@"m"]) continue;
        @autoreleasepool {
            NSString *stem=name.stringByDeletingPathExtension;
            NSString *one=CompileWithSDK(sources[name],work,5,stem,sdk);
            [compiled appendFormat:@"\n%@\n",one];
            if (![one hasPrefix:@"PASS:"]) return [@"FAIL: Project compilation stopped.\n" stringByAppendingString:compiled];
            [objects addObject:[work URLByAppendingPathComponent:[stem stringByAppendingString:@".o"]]];
        }
    }
    if (!objects.count) return @"FAIL: No Objective-C source files.";
    NSURL *exe = [app URLByAppendingPathComponent:@"Demo"];
    NSString *linked = LinkUIKitObjects(objects, exe, sdk);
    if (![linked hasPrefix:@"PASS:"]) return linked;
    if (![fm setAttributes:@{NSFilePosixPermissions:@0755} ofItemAtPath:exe.path error:&err])
        return [NSString stringWithFormat:@"FAIL: %@", err.localizedDescription];
    NSDictionary *plist = @{
        @"CFBundleIdentifier":settings[@"identifier"], @"CFBundleExecutable":@"Demo",
        @"CFBundleName":settings[@"name"], @"CFBundleDisplayName":settings[@"name"],
        @"CFBundlePackageType":@"APPL", @"CFBundleVersion":settings[@"build"], @"CFBundleShortVersionString":settings[@"version"],
        @"MinimumOSVersion":@"16.0", @"LSRequiresIPhoneOS":@YES, @"UIDeviceFamily":@[@1,@2],
        @"UILaunchScreen":@{}, @"CFBundleSupportedPlatforms":@[@"iPhoneOS"]
    };
    NSData *xml = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListXMLFormat_v1_0 options:0 error:&err];
    if (!xml || ![xml writeToURL:[app URLByAppendingPathComponent:@"Info.plist"] options:NSDataWritingAtomic error:&err])
        return [NSString stringWithFormat:@"FAIL: %@", err.localizedDescription];
    if (!WriteIPA(ipa, app, &err)) return [NSString stringWithFormat:@"FAIL: IPA packaging: %@", err.localizedDescription ?: @"invalid file size"];
    return [NSString stringWithFormat:@"PASS: local UIKit IPA created (%lu bytes).\n%@\n%@\n%@\nExternal signing and installation required.",
        (unsigned long)[[NSData dataWithContentsOfURL:ipa] length], ipa.path, compiled, linked];
}

NSString *BuildUIKitIPA(NSString *source, NSURL *dir, NSURL *sdk) {
    return BuildProjectIPA(@{@"main.m":source},DefaultProjectSettings(),dir,sdk);
}
