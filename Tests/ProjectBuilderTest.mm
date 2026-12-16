#import <Foundation/Foundation.h>
extern NSDictionary *DefaultProjectSettings(void);
extern BOOL ProjectSettingsValid(NSDictionary *);
extern BOOL ProjectFileNameValid(NSString *);
extern NSString *BuildProjectIPA(NSDictionary<NSString *,NSString *> *, NSDictionary *, NSURL *, NSURL *);
static NSUInteger compiledCount=0;
NSString *CompileWithSDK(NSString *source, NSURL *work, NSInteger language, NSString *stem, NSURL *sdk) {
    if (language!=5 || ![NSFileManager.defaultManager fileExistsAtPath:[work.path stringByAppendingPathComponent:@"Helper.h"]]) return @"FAIL: Missing staged header.";
    compiledCount++;
    NSURL *object=[work URLByAppendingPathComponent:[stem stringByAppendingString:@".o"]];
    return [source writeToURL:object atomically:YES encoding:NSUTF8StringEncoding error:nullptr] ? @"PASS: mock object" : @"FAIL: mock write";
}
NSString *LinkUIKitObjects(NSArray<NSURL *> *objects, NSURL *out, NSURL *sdk) {
    if (objects.count!=2 || compiledCount!=2) return @"FAIL: expected two objects";
    for (NSURL *obj in objects) if (![NSFileManager.defaultManager fileExistsAtPath:obj.path]) return @"FAIL: missing object";
    return [@"mock executable" writeToURL:out atomically:YES encoding:NSUTF8StringEncoding error:nullptr] ? @"PASS: mock link" : @"FAIL: mock link write";
}
int main(int argc,char **argv) {
    @autoreleasepool {
        if (argc!=2) return 2;
        NSURL *dir=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]] isDirectory:YES];
        NSURL *sdk=[dir URLByAppendingPathComponent:@"SDK" isDirectory:YES];
        NSFileManager *fm=NSFileManager.defaultManager;
        for (NSString *path in @[@"usr/include",@"usr/lib",@"System/Library/Frameworks/UIKit.framework/Headers",@"System/Library/Frameworks/Foundation.framework/Headers"]) {
            if (![fm createDirectoryAtURL:[sdk URLByAppendingPathComponent:path] withIntermediateDirectories:YES attributes:nil error:nullptr]) return 3;
        }
        for (NSString *path in @[@"usr/lib/libSystem.tbd",@"System/Library/Frameworks/UIKit.framework/Headers/UIKit.h",@"System/Library/Frameworks/Foundation.framework/Headers/Foundation.h"]) {
            if (![@"stub" writeToURL:[sdk URLByAppendingPathComponent:path] atomically:YES encoding:NSUTF8StringEncoding error:nullptr]) return 4;
        }
        NSDictionary *settings=@{@"name":@"Multi Test",@"identifier":@"com.ipmlxd.multitest",@"version":@"2.3",@"build":@"9"};
        if (!ProjectSettingsValid(DefaultProjectSettings()) || !ProjectSettingsValid(settings) ||
            ProjectFileNameValid(@"../bad.m") || ProjectFileNameValid(@"bad.cpp") || !ProjectFileNameValid(@"Helper.h")) return 5;
        NSString *result=BuildProjectIPA(@{@"main.m":@"#import \"Helper.h\"\nint main(){return helper();}",@"Helper.m":@"int helper(){return 0;}",@"Helper.h":@"int helper(void);"},settings,dir,sdk);
        NSLog(@"%@",result);
        return [result hasPrefix:@"PASS:"] ? 0 : 6;
    }
}
