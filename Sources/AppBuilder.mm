#include "SwiftExtras.h"
#include "SwiftPackageResources.h"
#import <Foundation/Foundation.h>
#include <zlib.h>
#include <stdint.h>
#include <string.h>
extern NSString *CompileProjectUnit(NSString *,NSURL *,NSString *,NSURL *,BOOL,BOOL,NSDictionary *,NSMutableArray *,NSMutableArray *,NSDictionary *,NSMutableArray *);
extern NSString *LinkUIKitProjectObjects(NSArray<NSURL *> *,NSURL *,NSURL *,NSArray<NSString *> *,BOOL);
extern NSString *CompileWithSDK(NSString *, NSURL *, NSInteger, NSString *, NSURL *);
extern NSString *LinkUIKitObjects(NSArray<NSURL *> *, NSURL *, NSURL *);
extern NSString *CompileWithOptions(NSString *, NSURL *, NSInteger, NSString *, NSURL *, BOOL);
extern NSString *LinkUIKitWithFrameworks(NSArray<NSURL *> *, NSURL *, NSURL *, NSArray<NSString *> *);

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
// ZIP32 stored entries, UTF-8 paths and Unix file permissions.
BOOL WriteProjectZIP(NSURL *ipa, NSDictionary<NSString *,NSData *> *entries, NSError **error) {
    if (!entries.count || entries.count>=65535) return NO;
    NSMutableData *zip = [NSMutableData data], *central = [NSMutableData data];
    for (NSString *name in [[entries allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        NSData *body = entries[name];
        NSData *path = [name dataUsingEncoding:NSUTF8StringEncoding];
        if (!body || body.length > 64*1024*1024 || zip.length+body.length>128*1024*1024 || !path.length || path.length>1024) return NO;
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
        BOOL executable=[name isEqual:@"Payload/Demo.app/Demo"] ||
            ([name hasPrefix:@"Payload/Demo.app/Frameworks/"] && name.pathComponents.count==5 &&
             [name.stringByDeletingLastPathComponent.lastPathComponent isEqual:[name.lastPathComponent stringByAppendingString:@".framework"]]);
        U32(central, (uint32_t)(executable ? 0100755 : 0100644) << 16);
        U32(central, offset); [central appendData:path];
    }
    uint32_t offset = (uint32_t)zip.length, size = (uint32_t)central.length;
    [zip appendData:central]; U32(zip, 0x06054b50); U16(zip, 0); U16(zip, 0);
    U16(zip, (uint16_t)entries.count); U16(zip, (uint16_t)entries.count); U32(zip, size); U32(zip, offset); U16(zip, 0);
    return [zip writeToURL:ipa options:NSDataWritingAtomic error:error];
}

static NSArray<NSString *> *IconNames(void) {
    return @[@"AppIcon60x60@2x.png",@"AppIcon60x60@3x.png",@"AppIcon76x76@2x.png",@"AppIcon83.5x83.5@2x.png"];
}
NSArray<NSString *> *AvailableProjectFrameworks(void) {
    return @[@"CoreGraphics",@"QuartzCore",@"CoreImage",@"CoreText",@"AVFoundation",@"AudioToolbox",@"WebKit",@"MapKit",@"CoreLocation",@"Security",@"Network",@"Metal",@"MetalKit",@"Photos",@"UserNotifications",@"CoreData",@"StoreKit",@"GameController",@"CoreMotion",@"Accelerate"];
}
BOOL ProjectResourceNameValid(NSString *name) {
    if (![name isKindOfClass:NSString.class] || name.length>100 || !name.length) return NO;
    if ([name rangeOfString:@"^[A-Za-z0-9_][A-Za-z0-9_.-]*[.](png|jpg|jpeg|json|txt|html|css|mp3|wav|ttf|otf|pdf|plist)$" options:NSRegularExpressionSearch|NSRegularExpressionCaseInsensitive].location==NSNotFound) return NO;
    NSString *lower=name.lowercaseString;
    return ![lower isEqualToString:@"info.plist"] && ![lower hasPrefix:@"appicon"];
}
static BOOL WriteIPA(NSURL *ipa, NSURL *app, NSDictionary *settings, NSError **error) {
    NSMutableDictionary *entries=[NSMutableDictionary dictionary];
    for (NSString *name in [@[@"Demo",@"Info.plist"] arrayByAddingObjectsFromArray:IconNames()]) {
        NSURL *url=[app URLByAppendingPathComponent:name];
        if (![NSFileManager.defaultManager fileExistsAtPath:url.path] && ![name isEqualToString:@"Demo"] && ![name isEqualToString:@"Info.plist"]) continue;
        NSData *data=[NSData dataWithContentsOfURL:url options:0 error:error];
        if (!data) return NO;
        entries[ [@"Payload/Demo.app/" stringByAppendingString:name] ]=data;
    }
    for (NSString *name in settings[@"resources"]) {
        NSData *data=[[NSData alloc] initWithBase64EncodedString:settings[@"resources"][name] options:0];
        if (!data) return NO;
        entries[ [@"Payload/Demo.app/" stringByAppendingString:name] ]=data;
    }
    if(!PackageAssetsValid(settings) || !PMExtrasValid(settings) || !PMEmbedFrameworks(entries,settings))return NO;
    for(NSString *key in settings[@"xcodeAssets"]){
        NSString *path=[@"Payload/Demo.app/" stringByAppendingString:key];
        if(entries[path])return NO;
        entries[path]=[[NSData alloc] initWithBase64EncodedString:settings[@"xcodeAssets"][key] options:0];
    }
    for(NSString *module in settings[@"swiftAssets"]){
        NSString *prefix=[NSString stringWithFormat:@"Payload/Demo.app/%@.bundle/",module];
        NSDictionary *info=@{@"CFBundleIdentifier":[@"dev.ipmlxd.assets." stringByAppendingString:[module stringByReplacingOccurrencesOfString:@"_" withString:@"-"]],
            @"CFBundlePackageType":@"BNDL",@"CFBundleName":module,@"CFBundleVersion":@"1",@"CFBundleDevelopmentRegion":@"en"};
        NSData *plist=[NSPropertyListSerialization dataWithPropertyList:info format:NSPropertyListXMLFormat_v1_0 options:0 error:error];
        if(!plist)return NO;
        entries[[prefix stringByAppendingString:@"Info.plist"]]=plist;
        NSDictionary *files=settings[@"swiftAssets"][module];
        for(NSString *file in files)entries[[prefix stringByAppendingString:file]]=[[NSData alloc] initWithBase64EncodedString:files[file] options:0];
    }
    return WriteProjectZIP(ipa,entries,error);
}
NSDictionary *DefaultProjectSettings(void) {
    return @{@"name":@"ipmlxd Demo", @"identifier":@"com.ipmlxd.generated.demo", @"version":@"1.0", @"build":@"1"};
}
BOOL ProjectFileNameValid(NSString *name);
BOOL ProjectSettingsValid(NSDictionary *settings) {
    if (![settings isKindOfClass:NSDictionary.class] || !PackageAssetsValid(settings) || !PMExtrasValid(settings)) return NO;
    for (NSString *key in @[@"name",@"identifier",@"version",@"build"]) {
        id v=settings[key]; if (![v isKindOfClass:NSString.class] || ![v length] || [v length]>120) return NO;
    }
    NSDictionary *patterns=@{@"identifier":@"^[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$", @"version":@"^[0-9]+([.][0-9]+){0,2}$", @"build":@"^[0-9]+([.][0-9]+){0,2}$"};
    for (NSString *key in patterns)
        if ([settings[key] rangeOfString:patterns[key] options:NSRegularExpressionSearch].location==NSNotFound) return NO;
    id configuration=settings[@"configuration"];
    if (configuration && ![@[@"Debug",@"Release"] containsObject:configuration]) return NO;
    id options=settings[@"objcOptions"];
    if(options){
        if(![options isKindOfClass:NSDictionary.class])return NO;
        for(id key in options)if(![@[@"arc",@"warnings",@"defines",@"cStandard",@"cppStandard"] containsObject:key])return NO;
        id arc=options[@"arc"],warnings=options[@"warnings"],defines=options[@"defines"];
        if(arc && (![arc isKindOfClass:NSNumber.class] || ![@[@YES,@NO] containsObject:arc]))return NO;
        if(warnings && ![@[@"Default",@"All",@"Errors"] containsObject:warnings])return NO;
        if(options[@"cStandard"] && ![@[@"gnu11",@"gnu17",@"gnu23",@"c11",@"c17",@"c23"] containsObject:options[@"cStandard"]])return NO;
        if(options[@"cppStandard"] && ![@[@"c++14",@"c++17",@"c++20",@"gnu++17",@"gnu++20"] containsObject:options[@"cppStandard"]])return NO;
        if(defines){
            if(![defines isKindOfClass:NSArray.class] || [defines count]>32)return NO;
            for(id d in defines)if(![d isKindOfClass:NSString.class] || [d length]>100 || [d rangeOfString:@"^[A-Za-z_][A-Za-z0-9_]*(=[A-Za-z0-9_+.-]+)?$" options:NSRegularExpressionSearch].location==NSNotFound)return NO;
        }
    }
    id frameworks=settings[@"frameworks"];
    if (frameworks) {
        if (![frameworks isKindOfClass:NSArray.class] || [frameworks count]>20) return NO;
        for (id name in frameworks) if (![AvailableProjectFrameworks() containsObject:name]) return NO;
        if ([NSSet setWithArray:frameworks].count != [frameworks count]) return NO;
    }
    id resources=settings[@"resources"];
    if (resources) {
        if (![resources isKindOfClass:NSDictionary.class] || [resources count]>20) return NO;
        NSUInteger total=0; NSMutableSet *seen=[NSMutableSet set];
        for (id name in resources) {
            if (!ProjectResourceNameValid(name) || [seen containsObject:[name lowercaseString]]) return NO;
            [seen addObject:[name lowercaseString]];
            id encoded=resources[name];
            if (![encoded isKindOfClass:NSString.class] || [encoded length]>1400000) return NO;
            NSData *body=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
            if (!body || body.length>1024*1024) return NO;
            total+=body.length; if (total>2*1024*1024) return NO;
        }
    }
    id icons=settings[@"icons"];
    if (icons) {
        if (![icons isKindOfClass:NSDictionary.class] || [icons count]!=IconNames().count) return NO;
        for (NSString *name in IconNames()) {
            id value=icons[name];
            if (![value isKindOfClass:NSString.class] || [value length]>512*1024) return NO;
            NSData *png=[[NSData alloc] initWithBase64EncodedString:value options:0];
            const uint8_t signature[]={137,80,78,71,13,10,26,10};
            if (png.length<33 || memcmp(png.bytes,signature,8)!=0) return NO;
            const uint8_t *p=(const uint8_t *)png.bytes;
            if (memcmp(p+12,"IHDR",4)!=0) return NO;
            uint32_t w=((uint32_t)p[16]<<24)|((uint32_t)p[17]<<16)|((uint32_t)p[18]<<8)|p[19];
            uint32_t h=((uint32_t)p[20]<<24)|((uint32_t)p[21]<<16)|((uint32_t)p[22]<<8)|p[23];
            NSDictionary *sizes=@{@"AppIcon60x60@2x.png":@120,@"AppIcon60x60@3x.png":@180,@"AppIcon76x76@2x.png":@152,@"AppIcon83.5x83.5@2x.png":@167};
            if (w!=[sizes[name] unsignedIntValue] || h!=w) return NO;
        }
    }
    id groups=settings[@"sourceGroups"],mapping=settings[@"sourceGroupMap"];
    if(groups && (![groups isKindOfClass:NSArray.class] || [groups count]>100))return NO;
    NSMutableSet *paths=[NSMutableSet set],*lower=[NSMutableSet set];
    for(id group in groups){
        if(![group isKindOfClass:NSString.class] || ![group length] || [group length]>160 || [lower containsObject:[group lowercaseString]])return NO;
        NSArray *parts=[group componentsSeparatedByString:@"/"];if(parts.count>6)return NO;
        for(NSString *part in parts)if(!part.length || part.length>40 || [part rangeOfString:@"^[\\p{L}0-9_ -]+$" options:NSRegularExpressionSearch].location==NSNotFound || ![[part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] isEqualToString:part])return NO;
        [paths addObject:group];[lower addObject:[group lowercaseString]];
    }
    for(NSString *group in paths){NSString *parent=[group stringByDeletingLastPathComponent];if(parent.length && ![paths containsObject:parent])return NO;}
    if(mapping){
        if(![mapping isKindOfClass:NSDictionary.class] || [mapping count]>100)return NO;
        for(id key in mapping)if(!ProjectFileNameValid(key) || ![mapping[key] isKindOfClass:NSString.class] || ![paths containsObject:mapping[key]])return NO;
    }
    // Settings also travel in project ZIP; keep their serialized size within the importer limit.
    NSData *encoded=[NSJSONSerialization dataWithJSONObject:settings options:0 error:nullptr];
    return encoded && encoded.length<=(settings[@"xcodeAssets"]?64:settings[@"swiftPackages"]?40:4)*1024*1024;
}
BOOL ProjectFileNameValid(NSString *name) {
    if (![name isKindOfClass:NSString.class] || !name.length || name.length>80 || [name rangeOfString:@"^[A-Za-z_][A-Za-z0-9_-]*[.](m|mm|h|hpp)$" options:NSRegularExpressionSearch].location==NSNotFound) return NO;
    return YES;
}
static BOOL IsObjCUnit(NSString *name){return [@[@"m",@"mm"] containsObject:name.pathExtension];}
NSDictionary *AnalyzeObjectiveCProject(NSDictionary<NSString *,NSString *> *sources,NSDictionary *settings,NSURL *sdk,NSDictionary *completion){
    NSMutableArray *fixes=[NSMutableArray array],*index=[NSMutableArray array],*suggestions=[NSMutableArray array];
    NSMutableString *log=[NSMutableString string];NSUInteger checked=0,failed=0;
    if(!SDKIsValid(sdk) || !ProjectSettingsValid(settings) || !sources.count || sources.count>100)return @{@"log":@"FAIL: Invalid project or missing SDK."};
    NSFileManager *fm=NSFileManager.defaultManager;
    // Resolve the temporary directory to the same spelling that Clang uses.
    NSURL *work=[[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES] URLByResolvingSymlinksInPath];
    if(![fm createDirectoryAtURL:work withIntermediateDirectories:NO attributes:nil error:nullptr])return @{@"log":@"FAIL: Cannot stage project."};
    NSMutableSet *seen=[NSMutableSet set];BOOL valid=YES;
    NSArray *names=[sources.allKeys sortedArrayUsingSelector:@selector(compare:)];
    for(NSString *name in names){
        NSString *body=sources[name];
        if(!ProjectFileNameValid(name) || [seen containsObject:name.lowercaseString] || ![body isKindOfClass:NSString.class] || body.length>2*1024*1024 || ![body writeToURL:[work URLByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:nullptr]){valid=NO;break;}
        [seen addObject:name.lowercaseString];
    }
    if(valid)for(NSString *name in names)if(IsObjCUnit(name) && (!completion || [name isEqual:completion[@"file"]])){
        @autoreleasepool{
            NSString *one=CompileProjectUnit(sources[name],work,name,sdk,NO,YES,settings[@"objcOptions"],fixes,completion?nil:index,completion,suggestions);
            checked++;if(![one hasPrefix:@"PASS:"])failed++;[log appendFormat:@"\n%@\n%@\n",name,one];
        }
    }
    [fm removeItemAtURL:work error:nullptr];
    NSString *summary=!valid?@"FAIL: Invalid project source or staging failure.":!checked?@"FAIL: No matching Objective-C source files.":[NSString stringWithFormat:@"%@: Objective-C check: %lu files, %lu failed. No linking or IPA packaging.\n%@",failed?@"FAIL":@"PASS",(unsigned long)checked,(unsigned long)failed,log];
    return @{@"log":summary,@"fixits":[[NSOrderedSet orderedSetWithArray:fixes] array],@"symbols":[[NSOrderedSet orderedSetWithArray:index] array],@"completions":suggestions};
}
NSString *CheckObjectiveCProject(NSDictionary<NSString *,NSString *> *sources, NSURL *sdk) {
    return AnalyzeObjectiveCProject(sources,DefaultProjectSettings(),sdk,nil)[@"log"];
}
// In-memory conservative incremental compilation: unchanged unit + all local headers
// + validated settings + SDK identity. Cache is never persisted or executed.
static NSDictionary *lastHeaderState=nil,*lastBuildSettings=nil;
static NSString *lastSDKIdentity=nil;
static NSMutableDictionary *unitCache=nil;
static NSUInteger cachedBytes=0;
void ResetObjectiveCBuildCache(void){lastHeaderState=nil;lastBuildSettings=nil;lastSDKIdentity=nil;unitCache=nil;cachedBytes=0;}
static NSString *PackageApplication(NSURL *ipa,NSURL *app,NSDictionary *settings,NSString *compiled,NSString *linked,NSString *minimum,NSString *kind){
    NSFileManager *fm=NSFileManager.defaultManager;NSError *err=nil;NSURL *exe=[app URLByAppendingPathComponent:@"Demo"];
    if (![fm setAttributes:@{NSFilePosixPermissions:@0755} ofItemAtPath:exe.path error:&err])
        return [NSString stringWithFormat:@"FAIL: %@", err.localizedDescription];
    NSMutableDictionary *plist = [@{
        @"CFBundleIdentifier":settings[@"identifier"], @"CFBundleExecutable":@"Demo",
        @"CFBundleName":settings[@"name"], @"CFBundleDisplayName":settings[@"name"],
        @"CFBundlePackageType":@"APPL", @"CFBundleVersion":settings[@"build"], @"CFBundleShortVersionString":settings[@"version"],
        @"MinimumOSVersion":minimum, @"LSRequiresIPhoneOS":@YES, @"UIDeviceFamily":@[@1,@2],
        @"UILaunchScreen":@{}, @"CFBundleSupportedPlatforms":@[@"iPhoneOS"]
    } mutableCopy];
    if (settings[@"icons"]) {
        for (NSString *name in IconNames()) {
            NSData *png=[[NSData alloc] initWithBase64EncodedString:settings[@"icons"][name] options:0];
            if (![png writeToURL:[app URLByAppendingPathComponent:name] options:NSDataWritingAtomic error:&err])
                return [NSString stringWithFormat:@"FAIL: Icon: %@",err.localizedDescription];
        }
        plist[@"CFBundleIcons"]=@{@"CFBundlePrimaryIcon":@{@"CFBundleIconFiles":@[@"AppIcon60x60"]}};
        plist[@"CFBundleIcons~ipad"]=@{@"CFBundlePrimaryIcon":@{@"CFBundleIconFiles":@[@"AppIcon60x60",@"AppIcon76x76",@"AppIcon83.5x83.5"]}};
    }
    NSData *xml = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListXMLFormat_v1_0 options:0 error:&err];
    if (!xml || ![xml writeToURL:[app URLByAppendingPathComponent:@"Info.plist"] options:NSDataWritingAtomic error:&err])
        return [NSString stringWithFormat:@"FAIL: %@", err.localizedDescription];
    if (!WriteIPA(ipa, app, settings, &err)) return [NSString stringWithFormat:@"FAIL: IPA packaging: %@", err.localizedDescription ?: @"invalid file size"];
    return [NSString stringWithFormat:@"PASS: local %@ IPA created (%lu bytes).\n%@\n%@\n%@\nExternal signing and installation required.", kind,
        (unsigned long)[[NSData dataWithContentsOfURL:ipa] length], ipa.path, compiled, linked];
}

NSString *PackageSwiftIPA(NSURL *ipa,NSURL *app,NSDictionary *settings,NSString *compiled,NSString *linked){return PackageApplication(ipa,app,settings,compiled,linked,@"17.0",@"Swift");}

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
    BOOL release=[settings[@"configuration"] isEqual:@"Release"],objcxx=NO;
    NSMutableDictionary *headers=[NSMutableDictionary dictionary];
    for(NSString *name in names){if(!IsObjCUnit(name))headers[name]=sources[name];else if([name.pathExtension isEqual:@"mm"])objcxx=YES;}
    NSString *sdkIdentity=[NSString stringWithFormat:@"%@:%@",sdk.path,[[fm attributesOfItemAtPath:sdk.path error:nullptr] objectForKey:NSFileModificationDate]];
    if(![lastHeaderState isEqual:headers] || ![lastBuildSettings isEqual:settings] || ![lastSDKIdentity isEqual:sdkIdentity]){ResetObjectiveCBuildCache();lastHeaderState=[headers copy];lastBuildSettings=[settings copy];lastSDKIdentity=sdkIdentity;unitCache=[NSMutableDictionary dictionary];}
    NSMutableString *compiled=[NSMutableString stringWithFormat:@"Configuration: %@\n",release ? @"Release" : @"Debug"];
    for (NSString *name in names) {
        if (!ProjectFileNameValid(name) || [seen containsObject:name.lowercaseString]) return @"FAIL: Invalid or duplicate source filename.";
        [seen addObject:name.lowercaseString];
        if ([sources[name] length]>2*1024*1024) return @"FAIL: Source file too large.";
        if (![sources[name] writeToURL:[work URLByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:&err])
            return [NSString stringWithFormat:@"FAIL: %@",err.localizedDescription];
    }
    for (NSString *name in names) {
        if (!IsObjCUnit(name)) continue;
        @autoreleasepool {
            NSString *stem=name.stringByDeletingPathExtension;
            NSURL *object=[work URLByAppendingPathComponent:[stem stringByAppendingString:[name.pathExtension isEqual:@"mm"]?@".mm.o":@".o"]];
            NSDictionary *cached=unitCache[name];
            // Only reuse when there are no includes of implementation units or __DATE__/__TIME__.
            BOOL cacheable=YES;
            NSRegularExpression *include=[NSRegularExpression regularExpressionWithPattern:@"(?m)^\\s*#\\s*(?:include|import|include_next)\\s+([^\\r\\n]+)" options:0 error:nullptr];
            for(NSString *body in sources.allValues){
                if([body containsString:@"__TIME__"] || [body containsString:@"__DATE__"] || [body containsString:@"__TIMESTAMP__"] || [body containsString:@"__has_include"] || [body containsString:@"include_next"] || [body containsString:@"%:"] || [body containsString:@"??="] || [body containsString:@"\\\n"]){cacheable=NO;break;}
                for(NSTextCheckingResult *match in [include matchesInString:body options:0 range:NSMakeRange(0,body.length)]){
                    NSString *target=[[body substringWithRange:[match rangeAtIndex:1]] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                    if([target hasPrefix:@"\""] && [target hasSuffix:@"\""] && target.length>2){NSString *header=[target substringWithRange:NSMakeRange(1,target.length-2)];if(!headers[header]){cacheable=NO;break;}}
                    else if([target rangeOfString:@"^<[A-Za-z0-9_./+-]+>$" options:NSRegularExpressionSearch].location==NSNotFound || [target containsString:@".."] || [target hasPrefix:@"</"]){cacheable=NO;break;}
                }
                if(!cacheable)break;
            }
            NSString *one=nil;
            if(cacheable && [cached[@"source"] isEqual:sources[name]] && [cached[@"object"] writeToURL:object atomically:YES])one=[NSString stringWithFormat:@"PASS: Reused unchanged object. (%@)\n%@",name,cached[@"log"]];
            else{
                one=CompileProjectUnit(sources[name],work,name,sdk,release,NO,settings[@"objcOptions"],nil,nil,nil,nil);
                NSData *bytes=[one hasPrefix:@"PASS:"]?[NSData dataWithContentsOfURL:object]:nil;
                cachedBytes-=[cached[@"object"] length];[unitCache removeObjectForKey:name];
                if(cacheable && bytes.length && cachedBytes+bytes.length<=24*1024*1024){unitCache[name]=@{@"source":sources[name],@"object":bytes,@"log":one};cachedBytes+=bytes.length;}
            }
            [compiled appendFormat:@"\n%@\n",one];
            if (![one hasPrefix:@"PASS:"]) return [@"FAIL: Project compilation stopped.\n" stringByAppendingString:compiled];
            [objects addObject:object];
        }
    }
    if (!objects.count) return @"FAIL: No Objective-C source files.";
    NSURL *exe = [app URLByAppendingPathComponent:@"Demo"];
    NSString *linked = LinkUIKitProjectObjects(objects, exe, sdk, settings[@"frameworks"] ?: @[],objcxx);
    if (![linked hasPrefix:@"PASS:"]) return [NSString stringWithFormat:@"%@\n%@",linked,compiled];
    return PackageApplication(ipa,app,settings,compiled,linked,@"16.0",@"UIKit");
}

NSString *BuildUIKitIPA(NSString *source, NSURL *dir, NSURL *sdk) {
    return BuildProjectIPA(@{@"main.m":source},DefaultProjectSettings(),dir,sdk);
}
