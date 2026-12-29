#include "../Sources/SwiftPreviews.hpp"
#include "../Sources/SceneBootstrap.h"
#include "../Sources/SwiftExtras.h"
#import <Foundation/Foundation.h>
extern NSDictionary *DefaultProjectSettings(void);
extern BOOL ProjectSettingsValid(NSDictionary *);
extern BOOL ProjectFileNameValid(NSString *);
extern NSString *BuildProjectIPA(NSDictionary<NSString *,NSString *> *, NSDictionary *, NSURL *, NSURL *);
extern BOOL WriteProjectZIP(NSURL *, NSDictionary<NSString *,NSData *> *, NSError **);
extern NSDictionary *ImportProjectAtURL(NSURL *,BOOL,BOOL *,BOOL *,NSString **);
extern NSDictionary *ReadProjectZIP(NSURL *, NSString **);
extern NSDictionary *ReadXcodeZIP(NSURL *, NSString **);
extern NSString *CheckObjectiveCProject(NSDictionary<NSString *,NSString *> *, NSURL *);
static NSUInteger checkedCount=0;
NSString *CheckObjectiveCSource(NSString *source, NSURL *work, NSString *stem, NSURL *sdk){checkedCount++;if(![NSFileManager.defaultManager fileExistsAtPath:[work.path stringByAppendingPathComponent:@"Helper.h"]])return @"FAIL: missing header";return [source containsString:@"broken"]?@"FAIL: mock syntax":@"PASS: mock syntax";}
static NSUInteger compiledCount=0;
NSString *CompileWithOptions(NSString *source, NSURL *work, NSInteger language, NSString *stem, NSURL *sdk, BOOL release) {
    if (!release) return @"FAIL: expected Release optimization.";
    if (language!=5 || ![NSFileManager.defaultManager fileExistsAtPath:[work.path stringByAppendingPathComponent:@"Helper.h"]]) return @"FAIL: Missing staged header.";
    compiledCount++;
    NSURL *object=[work URLByAppendingPathComponent:[stem stringByAppendingString:@".o"]];
    return [source writeToURL:object atomically:YES encoding:NSUTF8StringEncoding error:nullptr] ? @"PASS: mock object" : @"FAIL: mock write";
}
NSString *LinkUIKitWithFrameworks(NSArray<NSURL *> *objects, NSURL *out, NSURL *sdk, NSArray<NSString *> *frameworks) {
    if (![frameworks isEqual:@[@"CoreGraphics",@"WebKit"]]) return @"FAIL: expected selected frameworks.";
    if (objects.count!=2) return @"FAIL: expected two objects";
    for (NSURL *obj in objects) if (![NSFileManager.defaultManager fileExistsAtPath:obj.path]) return @"FAIL: missing object";
    return [@"mock executable" writeToURL:out atomically:YES encoding:NSUTF8StringEncoding error:nullptr] ? @"PASS: mock link" : @"FAIL: mock link write";
}
NSString *CompileProjectUnit(NSString *source,NSURL *work,NSString *name,NSURL *sdk,BOOL release,BOOL syntaxOnly,NSDictionary *options,NSMutableArray *fixes,NSMutableArray *index,NSDictionary *completion,NSMutableArray *suggestions){
    if(syntaxOnly)return CheckObjectiveCSource(source,work,name.stringByDeletingPathExtension,sdk);
    return CompileWithOptions(source,work,5,name.stringByDeletingPathExtension,sdk,release);
}
NSString *LinkUIKitProjectObjects(NSArray<NSURL *> *objects,NSURL *out,NSURL *sdk,NSArray<NSString *> *frameworks,BOOL objcxx){return LinkUIKitWithFrameworks(objects,out,sdk,frameworks);}
extern NSDictionary *ReadSwiftPackageZIP(NSURL *,NSString **);
#include "../Sources/PackageResolver.h"
#include "../Sources/PackageLockCheck.h"
extern NSDictionary *ReadSwiftSourceZIP(NSURL *,NSString **);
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
        NSString *versionFailure=CheckPackageVersions(dir);
        if(versionFailure){NSLog(@"Swift versions: %@",versionFailure);return 96;}
        NSString *lockFailure=CheckPackageLock(dir);
        if(lockFailure){NSLog(@"Swift lockfile: %@",lockFailure);return 95;}
        NSDictionary *settings=@{@"name":@"Multi Test",@"identifier":@"com.ipmlxd.multitest",@"version":@"2.3",@"build":@"9"};
        if (!ProjectSettingsValid(DefaultProjectSettings()) || !ProjectSettingsValid(settings) ||
            ProjectFileNameValid(@"../bad.m") || ProjectFileNameValid(@"bad.cpp") || !ProjectFileNameValid(@"Helper.h") || !ProjectFileNameValid(@"Bridge.mm") || !ProjectFileNameValid(@"Bridge.hpp")) return 5;
        NSDictionary *sources=@{@"main.m":@"#import \"Helper.h\"\nint main(){return helper();}",@"Helper.m":@"int helper(){return 0;}",@"Helper.h":@"int helper(void);"};
        NSData *iconJSON=[NSData dataWithContentsOfURL:[dir URLByAppendingPathComponent:@"icons.json"]];
        id icons=[NSJSONSerialization JSONObjectWithData:iconJSON options:0 error:nullptr];
        NSMutableDictionary *withIcons=[settings mutableCopy]; withIcons[@"icons"]=icons;
        withIcons[@"configuration"]=@"Release";
        withIcons[@"frameworks"]=@[@"CoreGraphics",@"WebKit"];
        withIcons[@"resources"]=@{@"hello.txt":[[@"hello resource" dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0]};
        withIcons[@"sourceGroups"]=@[@"Controllers",@"Controllers/UI",@"Models"];
        withIcons[@"sourceGroupMap"]=@{@"Helper.m":@"Controllers/UI",@"Helper.h":@"Models"};
        if (!icons || !ProjectSettingsValid(withIcons)) return 7;
        NSMutableDictionary *badGroups=[withIcons mutableCopy];badGroups[@"sourceGroups"]=@[@"Controllers",@"controllers"];if(ProjectSettingsValid(badGroups))return 16;
        badGroups=[withIcons mutableCopy];badGroups[@"sourceGroups"]=@[@"../bad"];if(ProjectSettingsValid(badGroups))return 17;
        badGroups=[withIcons mutableCopy];badGroups[@"sourceGroupMap"]=@{@"Helper.m":@"Missing"};if(ProjectSettingsValid(badGroups))return 18;
        badGroups=[withIcons mutableCopy];badGroups[@"sourceGroups"]=@[@"Missing/Child"];if(ProjectSettingsValid(badGroups))return 19;
        NSMutableDictionary *invalid=[withIcons mutableCopy]; invalid[@"resources"]=@{@"../bad.txt":@"YWJj"};
        if (ProjectSettingsValid(invalid)) return 13;
        invalid=[withIcons mutableCopy]; invalid[@"frameworks"]=@[@"-L"];
        if (ProjectSettingsValid(invalid)) return 14;
        invalid=[withIcons mutableCopy]; invalid[@"configuration"]=@"Custom";
        if (ProjectSettingsValid(invalid)) return 15;
        NSMutableDictionary *entries=[NSMutableDictionary dictionary];
        for (NSString *name in sources) entries[name]=[sources[name] dataUsingEncoding:NSUTF8StringEncoding];
        entries[@"project.json"]=[NSJSONSerialization dataWithJSONObject:withIcons options:0 error:nullptr];
        NSURL *zip=[dir URLByAppendingPathComponent:@"Roundtrip.zip"];
        if (!WriteProjectZIP(zip,entries,nullptr)) return 8;
        NSString *reason=nil;
        NSDictionary *pkg=ReadSwiftPackageZIP([dir URLByAppendingPathComponent:@"modules.zip"],&reason);
        if([pkg[@"modules"] count]!=2 || ![pkg[@"modules"][@"Second"][@"B.swift"] isEqual:@"import First"])return 60;
        if(![pkg[@"assets"][@"First"][@"en.lproj/Localizable.strings"] isEqual:@"aGk="])return 63;
        NSDictionary *tree=ReadSwiftPackageZIP([dir URLByAppendingPathComponent:@"LocalTree.zip"],&reason);
        if([tree[@"modules"] count]!=3 || !tree[@"remote"][@"LiveAnswer"])return 85;
        NSData *release=[NSData dataWithContentsOfURL:[dir URLByAppendingPathComponent:@"DynamicTest.zip"]];
        NSDictionary *live=PMResolve(tree,^NSData *(NSString *url,NSUInteger limit){return release;},&reason);
        if(!live || PMResolve(tree,^NSData *(NSString *url,NSUInteger limit){return [NSData data];},&reason))return 86;
        NSDictionary *liveSettings=@{@"swiftPackages":live[@"modules"],@"swiftExtras":live[@"extras"]};
        NSMutableDictionary *embedded=[NSMutableDictionary dictionary];
        if(!PMExtrasValid(liveSettings) || !PMEmbedFrameworks(embedded,liveSettings) || embedded.count!=3)return 87;
        if(!PMStageBinary(live[@"extras"][@"LiveAnswer"],@"LiveAnswer",dir,[NSMutableArray array]))return 88;
        if(!WriteProjectZIP([dir URLByAppendingPathComponent:@"Embedded.zip"],embedded,nullptr))return 89;
        reason=nil;
        NSDictionary *tools=ReadSwiftPackageZIP([dir URLByAppendingPathComponent:@"ToolsTest.zip"],&reason);
        if(!tools || [tools[@"needs"] count] || ![tools[@"extras"][@"Library"][@"macros"][@"answer"] isEqual:@"42"] ||
           ![tools[@"modules"][@"Library"][@"Generated.swift"] containsString:@"#answer()"])return 84;
        NSDictionary *xc=ReadSwiftPackageZIP([dir URLByAppendingPathComponent:@"StaticTest.zip"],&reason);
        if(!xc || ![xc[@"extras"][@"Bridge"][@"defines"] isEqual:@[@"LOCAL_TEST"]])return 80;
        NSDictionary *xcSettings=@{@"swiftPackages":xc[@"modules"],@"swiftExtras":xc[@"extras"]};
        if(!PMExtrasValid(xcSettings))return 81;
        NSMutableArray *archives=[NSMutableArray array];
        if(!PMStageBinary(xc[@"extras"][@"Answer"],@"Answer",dir,archives) || archives.count!=1)return 82;
        if(![NSFileManager.defaultManager fileExistsAtPath:[dir.path stringByAppendingPathComponent:@"Answer/include/Answer.h"]])return 83;
        NSString *revision=@"1111111111111111111111111111111111111111";
        NSDictionary *pin=@{@"location":@"https://gitlab.com/group/demo.git",@"state":@{@"revision":revision,@"version":@"1.1.0-beta.5"}};
        NSData *lock=[NSJSONSerialization dataWithJSONObject:@{@"version":@3,@"pins":@[pin]} options:0 error:nullptr];
        NSString *literal=@"let package = Package(dependencies: [.package(url: \"https://gitlab.com/group/demo.git\", \"1.1.0-beta.2\"..<\"1.1.0\")], targets: [.target(name: \"Client\")])";
        NSURL *client=[dir URLByAppendingPathComponent:@"Client.zip"];
        if(!WriteProjectZIP(client,@{@"Package.swift":[literal dataUsingEncoding:NSUTF8StringEncoding],@"Package.resolved":lock,@"Sources/Client/C.swift":[@"import Second" dataUsingEncoding:NSUTF8StringEncoding]},nullptr))return 71;
        NSDictionary *request=ReadSwiftPackageZIP(client,&reason);
        if(!request || ![request[@"lock"] isEqual:lock])return 72;
        NSDictionary *resolved=PMResolve(request,^NSData *(NSString *url,NSUInteger limit){
            if(![url isEqual:[@"https://gitlab.com/api/v4/projects/group%2Fdemo/repository/archive.zip?sha=" stringByAppendingString:revision]])return nil;
            return [NSData dataWithContentsOfURL:[dir URLByAppendingPathComponent:@"modules.zip"]];
        },&reason);
        if([resolved[@"modules"] count]!=3 || ![resolved[@"graph"][@"resolved"][@"version"] isEqual:@2])return 73;
        NSMutableDictionary *assetSettings=[DefaultProjectSettings() mutableCopy];
        assetSettings[@"swiftPackages"]=pkg[@"modules"];
        assetSettings[@"swiftAssets"]=pkg[@"assets"];
        if(!ProjectSettingsValid(assetSettings))return 64;
        assetSettings[@"swiftAssets"]=@{@"First":@{@"../escape.txt":@"aGk="}};
        if(ProjectSettingsValid(assetSettings))return 65;
        if(ReadSwiftPackageZIP([dir URLByAppendingPathComponent:@"bad-module.zip"],&reason))return 61;
        for(NSString *path in @[@"targets.zip",@"folder"]){
            BOOL swift=NO,xc=NO;
            NSDictionary *choice=ImportProjectAtURL([dir URLByAppendingPathComponent:path],[path isEqual:@"folder"],&swift,&xc,&reason);
            if(!xc || [choice[@"targetChoices"] count]!=2){NSLog(@"Targets: %@",reason);return 96;}
            NSDictionary *item=choice[@"targetChoices"][1];
            NSDictionary *(^load)(void)=item[@"load"];
            NSDictionary *read=load(),*project=read[@"project"],*cfg=project[@"settings"],*files=cfg[@"xcodeAssets"];
            if(![item[@"name"] isEqual:@"Sample"] || ![read[@"swift"] boolValue] ||
               ![files[@"cup@3x.png"] hasPrefix:@"iVBOR"] || !files[@"cup.png"] || !files[@"cup@2x.png"] || !files[@"ingredient/fruit@2x.png"] || !files[@"Base.lproj/Main.storyboardc/Scene.nib"] ||
               ![cfg[@"UIMainStoryboardFile"] isEqual:@"Main"] || !ProjectSettingsValid(cfg) ||
               ![cfg[@"catalogColorNames"][@"bubbles-background"] isEqual:@"bubblesBackground"]){
                NSLog(@"Resource import: %@ %@ keys=%@ settings=%@",path,read[@"error"] ?: project[@"notes"],files.allKeys,cfg.allKeys);return 97;
            }
        }
        NSDictionary *story=ReadSwiftSourceZIP([dir URLByAppendingPathComponent:@"story.zip"],&reason);
        NSDictionary *(^openStory)(void)=story[@"targetChoices"][1][@"load"];
        if(!openStory)return 98;
        NSDictionary *output=openStory()[@"project"];
        NSString *board=output[@"sources"][@"IPMStoryboard.swift"];
        if(![board containsString:@"NSLayoutConstraint"] || ![output[@"settings"][@"convertedStoryboards"] containsObject:@"Main"]){
            NSLog(@"Storyboard failure: %@",output[@"notes"]);return 99;
        }
        for(NSString *feature in @[@"UITabBarController",@"UINavigationController",@"addArrangedSubview",@"UIStoryboardSegue",@"registerForTraitChanges",@"contentLayoutGuide",@"setContentHuggingPriority",@"centerXWithinMargins",@"vc.show(next",@"appendRow(cell)",@"type: UICollectionViewCell.self",@"segue.perform()",@".isHidden = !show",@"cellRoot.addSubview"]){
            if(![board containsString:feature]){NSLog(@"Missing: %@",feature);return 101;}
        }
        NSString *delegate=output[@"sources"][@"SceneDelegate.swift"];
        NSString *prepared=IPMConnectScene(delegate,output[@"settings"][@"ipmSceneBoard"]);
        if(![prepared containsString:@"makeKeyAndVisible()"] || [delegate isEqual:prepared] ||
           ![prepared isEqual:IPMConnectScene(prepared,@"Main")] ||
           ![prepared writeToURL:[dir URLByAppendingPathComponent:@"scene.swift"] atomically:YES encoding:NSUTF8StringEncoding error:nullptr])return 102;
        auto clientCode=ipm::buildSource([output[@"sources"][@"App.swift"] UTF8String],{},{"Main"});
        if(![board writeToURL:[dir URLByAppendingPathComponent:@"board.swift"] atomically:YES encoding:NSUTF8StringEncoding error:nullptr] ||
           ![[NSString stringWithUTF8String:clientCode.c_str()] writeToURL:[dir URLByAppendingPathComponent:@"board-client.swift"] atomically:YES encoding:NSUTF8StringEncoding error:nullptr])return 100;
        NSDictionary *catalog=ReadSwiftSourceZIP([dir URLByAppendingPathComponent:@"catalog.zip"],&reason)[@"sources"];
        NSString *generated=catalog[@"IPMLXDCatalogColors.swift"],*sample=catalog[@"App.swift"];
        if(![generated containsString:@".displayP3"] || ![sample containsString:@"#Preview"])return 91;
        auto staged=ipm::buildSource(sample.UTF8String);
        if(staged.find("#Preview")!=std::string::npos || staged.size()!=strlen(sample.UTF8String))return 92;
        if(![generated writeToURL:[dir URLByAppendingPathComponent:@"catalog.swift"] atomically:YES encoding:NSUTF8StringEncoding error:nullptr] ||
           ![[NSString stringWithUTF8String:staged.c_str()] writeToURL:[dir URLByAppendingPathComponent:@"sample.swift"] atomically:YES encoding:NSUTF8StringEncoding error:nullptr])return 93;
        NSDictionary *mixed=ReadSwiftSourceZIP([dir URLByAppendingPathComponent:@"mixed.zip"],&reason);
        if([mixed[@"sources"] count]!=5 || !mixed[@"sources"][@"Bridge.mm"] || !mixed[@"sources"][@"Bridge.hpp"])return 62;
        reason=nil;
        NSDictionary *read=ReadProjectZIP(zip,&reason);
        if (![read[@"sources"] isEqual:sources] || ![read[@"settings"] isEqual:withIcons]) { NSLog(@"ZIP failure: %@",reason); return 9; }
        if (ReadProjectZIP([dir URLByAppendingPathComponent:@"unsafe.zip"],&reason)) return 10;
        NSDictionary *xcode=ReadXcodeZIP([dir URLByAppendingPathComponent:@"xcode.zip"],&reason);
        if (!xcode || [xcode[@"sources"] count]!=3 || ![xcode[@"sources"][@"main.m"] containsString:@"helper()"] ||
            ![xcode[@"settings"][@"identifier"] isEqual:@"com.example.xcode"] || ![xcode[@"settings"][@"name"] isEqual:@"Sample"] ||
            ![xcode[@"settings"][@"version"] isEqual:@"2.0"] || ![xcode[@"settings"][@"build"] isEqual:@"7"]) { NSLog(@"Xcode import failure: %@",reason); return 11; }
        if (ReadXcodeZIP([dir URLByAppendingPathComponent:@"swift.zip"],&reason)) return 12;
        NSString *check=CheckObjectiveCProject(sources,sdk);if(![check hasPrefix:@"PASS:"] || checkedCount!=2)return 20;
        NSMutableDictionary *broken=[sources mutableCopy];broken[@"Helper.m"]=@"broken";check=CheckObjectiveCProject(broken,sdk);if(![check hasPrefix:@"FAIL:"] || checkedCount!=4)return 21;
        NSMutableDictionary *badOptions=[withIcons mutableCopy];badOptions[@"objcOptions"]=@{@"defines":@[@"-load"]};if(ProjectSettingsValid(badOptions))return 22;
        badOptions[@"objcOptions"]=@{@"arc":@YES,@"warnings":@"Errors",@"defines":@[@"FEATURE=1"]};if(!ProjectSettingsValid(badOptions))return 23;
        badOptions[@"objcOptions"]=@{@"cppStandard":@"-load"};if(ProjectSettingsValid(badOptions))return 25;
        badOptions[@"objcOptions"]=@{@"cStandard":@"gnu17",@"cppStandard":@"c++20"};if(!ProjectSettingsValid(badOptions))return 26;
        NSString *result=BuildProjectIPA(sources,withIcons,dir,sdk);
        NSLog(@"%@",result);
        if(![result hasPrefix:@"PASS:"])return 6;
        result=BuildProjectIPA(sources,withIcons,dir,sdk);if(![result hasPrefix:@"PASS:"] || ![result containsString:@"Reused unchanged object"] || compiledCount!=2)return 24;
        NSMutableDictionary *updated=[sources mutableCopy];updated[@"Helper.h"]=@"int helper(void);\n// changed header";
        result=BuildProjectIPA(updated,withIcons,dir,sdk);if(![result hasPrefix:@"PASS:"] || [result containsString:@"Reused unchanged object"] || compiledCount!=4)return 27;
        updated[@"main.m"]=@"#import \"Helper.h\"\nint main(){return helper()+1;}";
        result=BuildProjectIPA(updated,withIcons,dir,sdk);if(![result hasPrefix:@"PASS:"] || ![result containsString:@"Reused unchanged object"] || compiledCount!=5)return 28;
        return 0;
    }
}
