// Included after Lab's interface. Only synthetic inputs may enter this runner.
#include <math.h>
#import <QuartzCore/QuartzCore.h>
extern BOOL ExtractGeneratedIPA(NSURL *,NSURL *,NSString **);

static NSURL *DTFolder(void) {
    NSURL *base=[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [base URLByAppendingPathComponent:@"DeviceTests" isDirectory:YES];
}
static NSURL *DTFile(NSString *name){return [DTFolder() URLByAppendingPathComponent:name];}
static NSString *DTMain(void){
    return @"#import <UIKit/UIKit.h>\n#import \"Value.h\"\n"
            "int main(int argc,char **argv){ @autoreleasepool { return value()==42 ? UIApplicationMain(argc,argv,nil,nil) : 1; } }";
}
static NSDictionary *DTProject(void){
    return @{@"main.m":DTMain(),@"Value.h":@"int value(void);",@"Value.m":@"int value(void){return 42;}"};
}
static NSString *DTCheck(BOOL ok,NSString *reason){
    return ok?@"PASS: OK":[@"FAIL: " stringByAppendingString:reason ?: @"No details"];
}
static BOOL DTMach(NSURL *file,uint32_t kind){
    NSData *data=[NSData dataWithContentsOfURL:file options:NSDataReadingMappedIfSafe error:nullptr];
    struct mach_header_64 h={};
    if(data.length<sizeof(h))return NO;
    [data getBytes:&h length:sizeof(h)];
    return h.magic==MH_MAGIC_64 && h.cputype==CPU_TYPE_ARM64 && h.filetype==kind && h.ncmds && h.sizeofcmds<=data.length-sizeof(h);
}
static NSString *DTInspect(NSURL *ipa,NSURL *dir,NSString *bundle,BOOL signedBuild){
    NSURL *stage=[dir URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    NSString *reason=nil;
    if(![NSFileManager.defaultManager createDirectoryAtURL:stage withIntermediateDirectories:NO attributes:nil error:nullptr] ||
       !ExtractGeneratedIPA(ipa,stage,&reason))return DTCheck(NO,reason ?: @"IPA extraction");
    NSURL *app=[stage URLByAppendingPathComponent:@"Payload/Demo.app"];
    NSDictionary *info=[NSDictionary dictionaryWithContentsOfURL:[app URLByAppendingPathComponent:@"Info.plist"]];
    BOOL valid=[info[@"CFBundleIdentifier"] isEqual:bundle] && [info[@"CFBundleExecutable"] isEqual:@"Demo"] &&
        DTMach([app URLByAppendingPathComponent:@"Demo"],MH_EXECUTE);
    if(signedBuild)for(NSString *name in @[@"embedded.mobileprovision",@"_CodeSignature/CodeResources"])
        valid=valid && [NSData dataWithContentsOfURL:[app URLByAppendingPathComponent:name]].length>0;
    return DTCheck(valid,@"Invalid Info.plist, ARM64 executable or signing files");
}
static UIView *DTFind(UIView *view,NSString *title){
    if([view isKindOfClass:UILabel.class] && [((UILabel *)view).text isEqual:title])return view;
    if([view isKindOfClass:UIButton.class] && [((UIButton *)view).currentTitle isEqual:title])return view;
    for(UIView *child in view.subviews){UIView *match=DTFind(child,title);if(match)return match;}
    return nil;
}
static double DTCPU(void){
    struct rusage r={};getrusage(RUSAGE_SELF,&r);
    return r.ru_utime.tv_sec+r.ru_stime.tv_sec+(r.ru_utime.tv_usec+r.ru_stime.tv_usec)/1e6;
}
static NSNumber *DTRAM(void){
    mach_task_basic_info_data_t m={};mach_msg_type_number_t n=MACH_TASK_BASIC_INFO_COUNT;
    if(task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&m,&n)!=KERN_SUCCESS)return @(-1);
    return @(m.resident_size);
}
static NSArray *DTImages(void){return @[@"UIKit.png",@"SwiftUI.png"];}
static BOOL DTSave(NSDictionary *record){
    NSData *json=[NSJSONSerialization dataWithJSONObject:record options:NSJSONWritingPrettyPrinted error:nullptr];
    return [json writeToURL:DTFile(@"report.json") options:NSDataWritingAtomic|NSDataWritingFileProtectionComplete error:nullptr];
}
static NSDictionary *DTLast(void){
    NSData *data=[NSData dataWithContentsOfURL:DTFile(@"report.json")];
    id object=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nullptr]:nil;
    return [object isKindOfClass:NSDictionary.class]?object:nil;
}
static NSURL *DTArchive(void){
    NSDictionary *record=DTLast();if(!record)return nil;
    NSMutableDictionary *items=[NSMutableDictionary dictionary];
    items[@"report.json"]=[NSData dataWithContentsOfURL:DTFile(@"report.json")];
    NSMutableString *text=[NSMutableString stringWithFormat:@"ipmlxd %@ (%@) · iOS %@\n%@ · %@\n",
        record[@"version"],record[@"build"],record[@"ios"],record[@"date"],record[@"state"]];
    if(record[@"suite"])[text appendFormat:@"%@\n",record[@"suite"]];
    if([record[@"current"] length])[text appendFormat:@"Interrupted during / Прервано на этапе: %@\n",record[@"current"]];
    for(NSDictionary *row in record[@"results"])[text appendFormat:@"\n%@ · %@ ms · RAM %@ bytes\n%@\n",
        [NSString stringWithFormat:@"%@ %@",row[@"stage"] ?: @"",row[@"test"]],row[@"ms"],row[@"ramAfter"],row[@"log"]];
    items[@"summary.txt"]=[text dataUsingEncoding:NSUTF8StringEncoding];
    for(NSString *name in DTImages()){
        NSData *png=[NSData dataWithContentsOfURL:DTFile(name)];if(png)items[name]=png;
    }
    NSURL *zip=DTFile(@"ipmlxd-tests.zip");
    return WriteProjectZIP(zip,items,nullptr)?zip:nil;
}

static NSArray *DTStages(void){
    return @[
        @[@"0",@[@"Editor",@"Files",@"Format"]],
        @[@"0.1.0",@[@"LLVM"]],
        @[@"0.2.0",@[@"C17",@"C++17",@"C++20",@"Diagnostics",@"LLD"]],
        @[@"0.3.0",@[@"Objective-C UIKit",@"Objective-C++"]],
        @[@"0.4.0",@[@"Swift",@"SwiftUI compile",@"Swift cycle",@"Swift modules",@"Swift resources",@"Swift mixed",@"Swift main.swift",@"Swift versions",@"Swift lockfile",@"Static XCFramework",@"Swift macro and plugin",@"Swift large package",@"Dynamic XCFramework",@"Binary checksum"]],
        @[@"0.5.0",@[@"UIKit",@"SwiftUI"]],
        @[@"0.6.0",@[@"SwiftUI IPA",@"UIKit IPA"]],
        @[@"0.7.0",@[@"Signing"]],
        @[@"0.8.0",@[@"Project ZIP"]]
    ];
}
@interface DeviceTests : UIViewController
@property(nonatomic) BOOL fullSuite;
@property(nonatomic,copy) NSDictionary *stageMap;
@property(nonatomic,strong) NSURL *sdk,*swiftSDK,*work;
@property(nonatomic,strong) NSDictionary *settings;
@property(nonatomic,copy) NSString *password;
@property(nonatomic,copy) CodeView *(^makeEditor)(void);
@property(nonatomic,copy) void (^finished)(void);
@property(nonatomic,strong) NSMutableDictionary *record;
@property(nonatomic,strong) NSMutableArray *results;
@property(nonatomic,strong) NSArray<NSString *> *steps;
@property(nonatomic,strong) UIProgressView *progress;
@property(nonatomic,strong) UITextView *output;
@property(nonatomic,strong) UILabel *status;
@property(nonatomic,strong) UIButton *stop,*share;
@property(nonatomic) BOOL cancelRequested,complete,wasIdleDisabled;
@end
@implementation DeviceTests
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor=UIColor.systemBackgroundColor;
    self.modalInPresentation=YES;
    self.status=[UILabel new];self.status.numberOfLines=0;self.status.font=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    self.progress=[UIProgressView new];
    self.output=[UITextView new];self.output.editable=NO;self.output.font=[UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];
    self.stop=[UIButton buttonWithType:UIButtonTypeSystem];self.stop.configuration=[UIButtonConfiguration tintedButtonConfiguration];
    [self.stop setTitle:AIText(@"Остановить",@"Stop") forState:UIControlStateNormal];
    [self.stop addTarget:self action:@selector(stopTapped) forControlEvents:UIControlEventTouchUpInside];
    self.share=[UIButton buttonWithType:UIButtonTypeSystem];self.share.configuration=[UIButtonConfiguration filledButtonConfiguration];
    [self.share setTitle:AIText(@"Поделиться ZIP",@"Share ZIP") forState:UIControlStateNormal];self.share.hidden=YES;
    [self.share addTarget:self action:@selector(exportReport) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *stack=[[UIStackView alloc] initWithArrangedSubviews:@[self.status,self.progress,self.output,self.share,self.stop]];
    stack.axis=UILayoutConstraintAxisVertical;stack.spacing=16;stack.translatesAutoresizingMaskIntoConstraints=NO;
    [self.view addSubview:stack];UILayoutGuide *g=self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[[stack.topAnchor constraintEqualToAnchor:g.topAnchor constant:20],
        [stack.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-16],
        [stack.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16]]];
}
- (void)stopTapped {
    if(self.complete){[self dismissViewControllerAnimated:YES completion:nil];return;}
    self.cancelRequested=YES;self.stop.enabled=NO;
    self.status.text=AIText(@"Остановка после текущей проверки…",@"Stopping after current check…");
}
- (void)exportReport {
    NSURL *zip=DTArchive();
    if(!zip){self.status.text=L(@"ZIP export failed");return;}
    UIActivityViewController *sheet=[[UIActivityViewController alloc] initWithActivityItems:@[zip] applicationActivities:nil];
    sheet.popoverPresentationController.sourceView=self.share;sheet.popoverPresentationController.sourceRect=self.share.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}
- (NSString *)interfaceCheck:(NSString *)name {
    if([name isEqual:@"Editor"]){
        CodeView *v=self.makeEditor();
        if(!v)return DTCheck(NO,@"Toolbar button, bracket pairing or syntax highlighting");
        v.text=@"int main(void) {\n    return 0;\n}\n";
        v.selectedRange=[v.text rangeOfString:@"0"];[v insertText:@"42"];
        if(![v.text containsString:@"return 42;"])return DTCheck(NO,@"Selection replacement");
        NSString *before=v.text;v.selectedRange=NSMakeRange(4,0);
        BOOL folded=[v toggleFoldAtSelection] && v.foldedRange.length>0;
        BOOL restored=[v toggleFoldAtSelection] && !v.foldedRange.length;
        return DTCheck(folded && restored && [v.text isEqual:before],@"Folding/unfolding changed source or failed");
    }
    BOOL swift=[name isEqual:@"SwiftUI"];
    if(!swift && ![name isEqual:@"UIKit"])return DTCheck(NO,@"Unknown preview");
    UIView *view=swift?CreateSwiftSourcePreview(@"@State private var n = 0\nText(\"Count \\(n)\")\nButton(\"Next\") { n += 1 }",YES,NO):
        CreateSourcePreview(@"UILabel *label = [UILabel new];\nlabel.text = @\"Test 42\";",NO,NO);
    view.frame=CGRectMake(0,0,390,600);[view layoutIfNeeded];
    BOOL ok=DTFind(view,@"Test 42")!=nil;
    if(swift){
        UIButton *button=(UIButton *)DTFind(view,@"Next");
        ok=[button isKindOfClass:UIButton.class] && DTFind(view,@"Count 0")!=nil;
        if(ok)[button sendActionsForControlEvents:UIControlEventTouchUpInside];
        ok=ok && DTFind(view,@"Count 1")!=nil;
    }
    [view layoutIfNeeded];
    UIGraphicsImageRenderer *renderer=[[UIGraphicsImageRenderer alloc] initWithSize:view.bounds.size];
    NSData *image=[renderer PNGDataWithActions:^(UIGraphicsImageRendererContext *c){[view.layer renderInContext:c.CGContext];}];
    if(![image writeToURL:DTFile([name stringByAppendingPathExtension:@"png"]) atomically:YES])return DTCheck(NO,@"Preview screenshot");
    return DTCheck(ok,@"Preview content or button action");
}
- (NSString *)check:(NSString *)name {
    NSURL *dir=self.work;
    NSFileManager *fm=NSFileManager.defaultManager;
    NSString *reason=nil;
    if([name isEqual:@"Files"]){
        NSURL *a=[dir URLByAppendingPathComponent:@"Test.m"],*b=[dir URLByAppendingPathComponent:@"Moved.m"];
        NSString *source=@"// Привет 42";
        BOOL ok=[source writeToURL:a atomically:YES encoding:NSUTF8StringEncoding error:nullptr] &&
            [fm moveItemAtURL:a toURL:b error:nullptr] &&
            [[NSString stringWithContentsOfURL:b encoding:NSUTF8StringEncoding error:nullptr] isEqual:source] &&
            [fm removeItemAtURL:b error:nullptr] && ![fm fileExistsAtPath:b.path];
        return DTCheck(ok,@"Create, rename, UTF-8 read or delete");
    }
    if([name isEqual:@"Project ZIP"]){
        NSMutableDictionary *entries=[NSMutableDictionary dictionary];
        for(NSString *file in DTProject())entries[file]=[DTProject()[file] dataUsingEncoding:NSUTF8StringEncoding];
        entries[@"project.json"]=[NSJSONSerialization dataWithJSONObject:self.settings options:0 error:nullptr];
        NSURL *archive=[dir URLByAppendingPathComponent:@"project.zip"];
        if(!WriteProjectZIP(archive,entries,nullptr))return DTCheck(NO,@"Write ZIP");
        NSDictionary *result=ReadProjectZIP(archive,&reason);
        return DTCheck([result[@"sources"] isEqual:DTProject()] && [result[@"settings"] isEqual:self.settings],reason ?: @"ZIP round trip");
    }
    if([name isEqual:@"Format"]){
        NSString *code=@"int f(){return 42;}";
        NSString *out=FormatNativeSourceRange(code,NO,NSMakeRange(0,code.length));
        return DTCheck([out containsString:@"return 42;"] && ![out isEqual:code],@"clang-format");
    }
    if([name isEqual:@"LLVM"])return Generate(@"define i32 @answer() {\nentry:\n ret i32 42\n}\n",dir);
    if([name isEqual:@"C17"])return CompileSource(@"_Static_assert(__STDC_VERSION__ >= 201710L, \"C17\"); int value(void){return 42;}",dir,1,@"c17");
    if([name isEqual:@"C++17"])return CompileSource(@"int value(){if constexpr(true) return 42; else return 0;}",dir,2,@"cpp17");
    if([name isEqual:@"C++20"])return CompileSource(@"consteval int answer(){return 42;} int value(){return answer();}",dir,3,@"cpp20");
    if([name isEqual:@"Diagnostics"]){
        NSString *log=CompileSource(@"int bad(void){ return missing_symbol; }",dir,1,@"invalid");
        return DTCheck([log hasPrefix:@"FAIL:"] && [log containsString:@"missing_symbol"] &&
            ![fm fileExistsAtPath:[dir URLByAppendingPathComponent:@"invalid.o"].path],@"Invalid C was accepted or had no symbol diagnostic");
    }
    if([name isEqual:@"LLD"]){
        NSString *log=GenerateLinked(@"extern int value(void); int main(void){return value();}",@"int value(void){return 42;}",dir);
        if([log hasPrefix:@"PASS:"] && !DTMach([dir URLByAppendingPathComponent:@"linked.macho"],MH_EXECUTE))return DTCheck(NO,@"Invalid LLD output");
        return log;
    }
    NSURL *ipa=[dir URLByAppendingPathComponent:@"Demo-unsigned.ipa"];
    NSString *bundle=self.settings[@"identifier"];
    if([name isEqual:@"Objective-C UIKit"]){
        if(!SDKIsValid(self.sdk))return @"SKIP: iPhoneOS SDK";
        return CompileProjectUnit(@"#import <UIKit/UIKit.h>\nUILabel *makeLabel(void){UILabel *v=[UILabel new];v.text=@\"OK\";return v;}",dir,@"UIKitProbe.m",self.sdk,NO,NO,nil,nil,nil,nil,nil);
    }
    if([name isEqual:@"Objective-C++"] || [name isEqual:@"UIKit IPA"]){
        if(!SDKIsValid(self.sdk))return @"SKIP: iPhoneOS SDK";
        if([name isEqual:@"Objective-C++"])return CompileProjectUnit(@"#import <Foundation/Foundation.h>\nint answer(){ @autoreleasepool {return 42;} }",dir,@"Probe.mm",self.sdk,NO,NO,nil,nil,nil,nil,nil);
        NSString *log=BuildProjectIPA(DTProject(),self.settings,dir,self.sdk);
        if(![log hasPrefix:@"PASS:"])return log;
        NSString *inspect=DTInspect(ipa,dir,bundle,NO);
        return [inspect hasPrefix:@"PASS:"]?log:inspect;
    }
    if([name isEqual:@"Signing"]){
        if(!self.password)return @"SKIP: Signing not selected or credentials unavailable";
        if(![fm fileExistsAtPath:ipa.path])return @"SKIP: No UIKit IPA";
        NSURL *signedIPA=[dir URLByAppendingPathComponent:@"signed.ipa"];
        NSString *log=SignGeneratedIPA(ipa,signedIPA,SigningData(@"p12"),SigningData(@"profile"),self.password,bundle);
        return [log hasPrefix:@"PASS:"]?DTInspect(signedIPA,dir,bundle,YES):log;
    }
    if([name isEqual:@"Dynamic XCFramework"] || [name isEqual:@"Binary checksum"]){
        NSURL *url=[NSBundle.mainBundle URLForResource:@"LocalTree" withExtension:@"zip"];
        NSURL *binary=[NSBundle.mainBundle URLForResource:@"DynamicTest" withExtension:@"zip"];
        if(!url || !binary)return DTCheck(NO,@"Missing dynamic fixtures");
        NSDictionary *tree=ReadSwiftPackageZIP(url,&reason);
        if([tree[@"modules"] count]!=3 || !tree[@"remote"][@"LiveAnswer"])return DTCheck(NO,reason ?: @"Local dependency graph");
        NSData *bytes=[NSData dataWithContentsOfURL:binary];
        if([name isEqual:@"Binary checksum"]){
            NSMutableData *changed=[bytes mutableCopy];[changed appendBytes:"x" length:1];
            NSDictionary *bad=PMResolve(tree,^NSData *(NSString *path,NSUInteger limit){return changed;},&reason);
            return DTCheck(!bad && [reason containsString:@"SHA-256"],@"Modified release was not rejected by checksum");
        }
        if(!SwiftCompilerPresent() || !SwiftSDKReady(self.swiftSDK))return @"SKIP: Swift compiler or SDK";
        NSDictionary *live=PMResolve(tree,^NSData *(NSString *path,NSUInteger limit){return bytes;},&reason);
        if(!live)return DTCheck(NO,reason ?: @"Binary ZIP");
        NSMutableDictionary *options=[self.settings mutableCopy];
        options[@"swiftPackages"]=live[@"modules"];options[@"swiftExtras"]=live[@"extras"];
        NSURL *work=[dir URLByAppendingPathComponent:@"DynamicBuild" isDirectory:YES];
        if(![fm createDirectoryAtURL:work withIntermediateDirectories:YES attributes:nil error:nullptr])return DTCheck(NO,@"Build directory");
        NSString *log=BuildSwiftWorkspace(@{@"main.swift":@"import Client\nprint(readAnswer())"},options,work,self.swiftSDK,YES);
        if(![log hasPrefix:@"PASS:"])return log;
        NSURL *check=[work URLByAppendingPathComponent:@"Check" isDirectory:YES];
        if(![fm createDirectoryAtURL:check withIntermediateDirectories:YES attributes:nil error:nullptr] ||
           !ExtractGeneratedIPA([work URLByAppendingPathComponent:@"Demo-unsigned.ipa"],check,&reason))return DTCheck(NO,reason ?: @"Dynamic IPA");
        NSURL *folder=[check URLByAppendingPathComponent:@"Payload/Demo.app/Frameworks/LiveAnswer.framework"];
        NSData *exe=[NSData dataWithContentsOfURL:[check URLByAppendingPathComponent:@"Payload/Demo.app/Demo"]];
        NSData *idBytes=[@"@rpath/LiveAnswer.framework/LiveAnswer" dataUsingEncoding:NSUTF8StringEncoding];
        NSData *pathBytes=[@"@executable_path/Frameworks" dataUsingEncoding:NSUTF8StringEncoding];
        BOOL valid=exe.length && [exe rangeOfData:idBytes options:0 range:NSMakeRange(0,exe.length)].location!=NSNotFound &&
            [exe rangeOfData:pathBytes options:0 range:NSMakeRange(0,exe.length)].location!=NSNotFound &&
            DTMach([folder URLByAppendingPathComponent:@"LiveAnswer"],MH_DYLIB) &&
            [fm fileExistsAtPath:[folder.path stringByAppendingPathComponent:@"en.lproj/Test.strings"]] &&
            ![fm fileExistsAtPath:[folder.path stringByAppendingPathComponent:@"_CodeSignature"]];
        return DTCheck(valid,@"Embedded framework, resources or load paths invalid");
    }
    if([name isEqual:@"Swift large package"]){
        NSMutableDictionary *entries=[NSMutableDictionary dictionary];
        NSMutableArray *targets=[NSMutableArray array];
        for(int i=0;i<10;i++){
            [targets addObject:[NSString stringWithFormat:@".target(name: \"Module%d\")",i]];
            for(int j=0;j<40;j++)entries[[NSString stringWithFormat:@"Sources/Module%d/Value%d.swift",i,j]]=[[NSString stringWithFormat:@"public let value%d = %d",j,j] dataUsingEncoding:NSUTF8StringEncoding];
        }
        entries[@"Package.swift"]=[[NSString stringWithFormat:@"let package = Package(name: \"Many\", targets: [%@])",[targets componentsJoinedByString:@","]] dataUsingEncoding:NSUTF8StringEncoding];
        NSURL *zip=[dir URLByAppendingPathComponent:@"Many.zip"];
        if(!WriteProjectZIP(zip,entries,nullptr))return DTCheck(NO,@"Large ZIP");
        NSDictionary *pkg=ReadSwiftPackageZIP(zip,&reason);
        return DTCheck([pkg[@"modules"] count]==10 && [pkg[@"modules"][@"Module9"] count]==40 && SwiftPackagesValid(pkg[@"modules"]),reason ?: @"400 files");
    }
    if([name isEqual:@"Swift macro and plugin"]){
        if(!SwiftCompilerPresent() || !SwiftSDKReady(self.swiftSDK))return @"SKIP: Swift compiler or SDK";
        NSURL *zip=[NSBundle.mainBundle URLForResource:@"ToolsTest" withExtension:@"zip"];
        if(!zip)return DTCheck(NO,@"Missing ToolsTest.zip");
        NSDictionary *pkg=ReadSwiftPackageZIP(zip,&reason);
        if(!pkg[@"modules"][@"Library"][@"Generated.swift"] || [pkg[@"needs"] count] ||
            ![pkg[@"extras"][@"Library"][@"macros"][@"answer"] isEqual:@"42"])return DTCheck(NO,reason ?: @"Macro/plugin import");
        NSMutableDictionary *settings=[self.settings mutableCopy];
        settings[@"swiftPackages"]=pkg[@"modules"];settings[@"swiftExtras"]=pkg[@"extras"];
        NSURL *sandbox=[dir URLByAppendingPathComponent:@"ToolsTest" isDirectory:YES];
        if(![fm createDirectoryAtURL:sandbox withIntermediateDirectories:YES attributes:nil error:nullptr])return DTCheck(NO,@"Cannot create test folder");
        NSString *log=BuildSwiftWorkspace(@{@"main.swift":@"import Library\nprint(generated(), #answer())"},settings,sandbox,self.swiftSDK,YES);
        if(![log hasPrefix:@"PASS:"])return log;
        return DTInspect([sandbox URLByAppendingPathComponent:@"Demo-unsigned.ipa"],sandbox,bundle,NO);
    }
    if([name isEqual:@"Static XCFramework"]){
        if(!SwiftCompilerPresent() || !SwiftSDKReady(self.swiftSDK))return @"SKIP: Swift compiler or SDK";
        NSURL *zip=[NSBundle.mainBundle URLForResource:@"StaticTest" withExtension:@"zip"];
        if(!zip)return DTCheck(NO,@"Missing StaticTest.zip");
        NSDictionary *pkg=ReadSwiftPackageZIP(zip,&reason);
        if(!pkg[@"extras"][@"Answer"][@"archive"])return DTCheck(NO,reason ?: @"Missing static slice");
        NSMutableDictionary *settings=[self.settings mutableCopy];
        settings[@"swiftPackages"]=pkg[@"modules"];settings[@"swiftExtras"]=pkg[@"extras"];
        NSURL *sandbox=[dir URLByAppendingPathComponent:@"StaticTest" isDirectory:YES];
        if(![fm createDirectoryAtURL:sandbox withIntermediateDirectories:YES attributes:nil error:nullptr])return DTCheck(NO,@"Cannot create test folder");
        NSString *log=BuildSwiftWorkspace(@{@"main.swift":@"import Bridge\nprint(result())"},settings,sandbox,self.swiftSDK,YES);
        if(![log hasPrefix:@"PASS:"])return log;
        return DTInspect([sandbox URLByAppendingPathComponent:@"Demo-unsigned.ipa"],sandbox,bundle,NO);
    }
    if([name isEqual:@"Swift lockfile"]){
        NSString *sha=@"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
        NSString *next=@"cccccccccccccccccccccccccccccccccccccccc";
        NSURL *archive=[dir URLByAppendingPathComponent:@"GitLab.zip"];
        if(!WriteProjectZIP(archive,@{@"Package.swift":[@"// local" dataUsingEncoding:NSUTF8StringEncoding],@"Sources/Lib/File.swift":[@"public let value = 2" dataUsingEncoding:NSUTF8StringEncoding]},nullptr))return DTCheck(NO,@"GitLab fixture");
        NSMutableDictionary *input=[@{@"modules":@{},@"assets":@{},@"needs":@[@[@"gitlab.com:team/lib",@"branch",@"feature/test"]]} mutableCopy];
        __block NSString *revision=sha;
        __block int calls=0;
        NSData *(^mock)(NSString *,NSUInteger)=^NSData *(NSString *url,NSUInteger limit){
            if([url isEqual:@"https://gitlab.com/api/v4/projects/team%2Flib/repository/branches/feature%2Ftest"]){
                ++calls;
                return [NSJSONSerialization dataWithJSONObject:@{@"commit":@{@"id":revision}} options:0 error:nullptr];
            }
            if([url hasPrefix:@"https://gitlab.com/api/v4/projects/team%2Flib/repository/archive.zip?sha="] &&
               ([url hasSuffix:sha] || [url hasSuffix:next]))return [NSData dataWithContentsOfURL:archive];
            return nil;
        };
        NSDictionary *one=PMResolve(input,mock,&reason);
        if(!one || calls!=1)return DTCheck(NO,reason ?: @"GitLab branch");
        input[@"lock"]=[NSJSONSerialization dataWithJSONObject:one[@"graph"][@"resolved"] options:0 error:nullptr];
        revision=next;
        NSDictionary *pinned=PMResolve(input,mock,&reason);
        if(![one isEqual:pinned] || calls!=1)return DTCheck(NO,@"Lock drift");
        [input removeObjectForKey:@"lock"];
        NSDictionary *fresh=PMResolve(input,mock,&reason);
        if(calls!=2 || ![fresh[@"graph"][@"resolved"][@"pins"][0][@"state"][@"revision"] isEqual:next])return DTCheck(NO,@"Update");
        input[@"needs"]=@[@[@"gitlab.com:team/lib",@"revision",sha]];
        NSDictionary *fixed=PMResolve(input,mock,&reason);
        return DTCheck(fixed[@"modules"][@"Lib"] && calls==2,@"Revision lookup");
    }
    if([name isEqual:@"Swift versions"]){
        NSURL *zip=[dir URLByAppendingPathComponent:@"VersionTest.zip"];
        NSString *manifest=@"let package = Package(name: \"Root\", dependencies: [.package(url: \"https://github.com/example/base.git\", from: \"1.1.0\")], targets: [.target(name: \"Root\")])";
        if(!WriteProjectZIP(zip,@{@"Package.swift":[manifest dataUsingEncoding:NSUTF8StringEncoding],@"Sources/Root/R.swift":[@"import Base" dataUsingEncoding:NSUTF8StringEncoding]},nullptr))return DTCheck(NO,@"Root ZIP");
        NSDictionary *root=ReadSwiftPackageZIP(zip,&reason);
        if([root[@"needs"] count]!=1)return DTCheck(NO,reason ?: @"Manifest dependencies");
        NSURL *lib=[dir URLByAppendingPathComponent:@"BaseTest.zip"];
        if(!WriteProjectZIP(lib,@{@"Package.swift":[@"// fixture" dataUsingEncoding:NSUTF8StringEncoding],@"Sources/Base/B.swift":[@"public let n = 1" dataUsingEncoding:NSUTF8StringEncoding]},nullptr))return DTCheck(NO,@"Library ZIP");
        NSString *sha=@"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
        NSData *tags=[NSJSONSerialization dataWithJSONObject:@[@{@"name":@"2.0.0",@"commit":@{@"sha":sha}},@{@"name":@"v1.2.0",@"commit":@{@"sha":sha}}] options:0 error:nullptr];
        NSData *(^fixture)(NSString *,NSUInteger)=^NSData *(NSString *url,NSUInteger limit){
            if([url isEqual:@"https://api.github.com/repos/example/base/tags?per_page=100"])return tags;
            if([url isEqual:[@"https://codeload.github.com/example/base/zip/" stringByAppendingString:sha]])return [NSData dataWithContentsOfURL:lib];
            return nil;
        };
        NSDictionary *resolved=PMResolve(root,fixture,&reason);
        if(!resolved[@"modules"][@"Base"] || ![resolved[@"versions"] isEqual:@[@"example/base v1.2.0"]])return DTCheck(NO,reason ?: @"Version selection");
        NSMutableDictionary *bad=[root mutableCopy];
        bad[@"needs"]=@[root[@"needs"][0],@[@"example/base",@"exact",@"2.0.0"]];
        return DTCheck(!PMResolve(bad,fixture,&reason),@"Accepted incompatible versions");
    }
    if([name isEqual:@"Swift cycle"]){
        NSDictionary *loop=@{@"Left":@{@"L.swift":@"import Right"},@"Right":@{@"R.swift":@"import Left"}};
        return DTCheck(SwiftPackageOrder(loop,nil)!=nil,@"Circular package imports were accepted");
    }
    if([name isEqual:@"Swift resources"]){
        if(!SwiftCompilerPresent() || !SwiftSDKReady(self.swiftSDK))return @"SKIP: Swift compiler or SDK";
        NSURL *sandbox=[dir URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        if(![fm createDirectoryAtURL:sandbox withIntermediateDirectories:NO attributes:nil error:nullptr])return DTCheck(NO,@"Staging");
        NSURL *archive=[sandbox URLByAppendingPathComponent:@"Example.zip"];
        NSData *asset=[@"\"hello\" = \"ipmlxd\";" dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *entries=@{@"Package.swift":[@"let package = Package(name: \"Demo\", targets: [.target(name: \"LocalExample\", path: \"Code/Lib\", exclude: [\"Skip\"], sources: [\"Example.swift\"], resources: [.process(\"en.lproj\")])])" dataUsingEncoding:NSUTF8StringEncoding],
            @"Code/Lib/Skip/Bad.swift":[@"#error" dataUsingEncoding:NSUTF8StringEncoding],
            @"Code/Lib/Unused.swift":[@"#error" dataUsingEncoding:NSUTF8StringEncoding],
            @"Code/Lib/Example.swift":[@"import Foundation\npublic func greeting() -> String { Bundle.module.localizedString(forKey: \"hello\", value: nil, table: nil) }" dataUsingEncoding:NSUTF8StringEncoding],
            @"Code/Lib/en.lproj/Localizable.strings":asset};
        if(!WriteProjectZIP(archive,entries,nullptr))return DTCheck(NO,@"Resource ZIP");
        NSDictionary *pkg=ReadSwiftPackageZIP(archive,&reason);
        if(!pkg[@"assets"][@"LocalExample"])return DTCheck(NO,reason ?: @"Resource import");
        NSMutableDictionary *settings=[self.settings mutableCopy];
        settings[@"swiftPackages"]=pkg[@"modules"];settings[@"swiftAssets"]=pkg[@"assets"];
        NSString *log=BuildSwiftWorkspace(@{@"main.swift":@"import LocalExample\nprint(greeting())"},settings,sandbox,self.swiftSDK,YES);
        if(![log hasPrefix:@"PASS:"])return log;
        NSURL *output=[sandbox URLByAppendingPathComponent:@"Demo-unsigned.ipa"];
        NSURL *stage=[sandbox URLByAppendingPathComponent:@"Check" isDirectory:YES];
        if(![fm createDirectoryAtURL:stage withIntermediateDirectories:NO attributes:nil error:nullptr] ||
           !ExtractGeneratedIPA(output,stage,&reason))return DTCheck(NO,reason);
        NSURL *folder=[stage URLByAppendingPathComponent:@"Payload/Demo.app/LocalExample.bundle"];
        NSBundle *resources=[NSBundle bundleWithURL:folder];
        NSURL *file=[resources URLForResource:@"Localizable" withExtension:@"strings" subdirectory:nil localization:@"en"];
        return DTCheck(file && [[NSData dataWithContentsOfURL:file] isEqual:asset],@"Resource bundle missing or corrupted");
    }
    if([name isEqual:@"Swift modules"] || [name isEqual:@"Swift mixed"] || [name isEqual:@"Swift main.swift"]){
        if(!SwiftCompilerPresent())return @"SKIP: Swift compiler";
        if(!SwiftSDKReady(self.swiftSDK))return @"SKIP: Swift SDK";
        NSURL *sandbox=[dir URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        if(![fm createDirectoryAtURL:sandbox withIntermediateDirectories:NO attributes:nil error:nullptr])return DTCheck(NO,@"Staging");
        NSMutableDictionary *settings=[self.settings mutableCopy];
        NSDictionary *sources=nil;
        if([name isEqual:@"Swift modules"]){
            NSURL *zip=[sandbox URLByAppendingPathComponent:@"Libraries.zip"];
            NSDictionary *files=@{@"Package.swift":@"// swift-tools-version: 5.9\nimport PackageDescription\nlet package = Package(name: \"Test\", targets: [.target(name: \"BaseKit\"), .target(name: \"AnswerKit\", dependencies: [\"BaseKit\"])])",
                @"Sources/BaseKit/Base.swift":@"/*\nimport AnswerKit\n*/\npublic func value() -> Int { 21 }",
                @"Sources/AnswerKit/Answer.swift":@"import BaseKit\npublic func answer() -> Int { value() * 2 }"};
            NSMutableDictionary *entries=[NSMutableDictionary dictionary];
            for(NSString *path in files)entries[path]=[files[path] dataUsingEncoding:NSUTF8StringEncoding];
            if(!WriteProjectZIP(zip,entries,nullptr))return DTCheck(NO,@"Package ZIP write");
            NSDictionary *pkg=ReadSwiftPackageZIP(zip,&reason);
            if([pkg[@"modules"] count]!=2)return DTCheck(NO,reason ?: @"Module count");
            settings[@"swiftPackages"]=pkg[@"modules"];
            sources=@{@"App.swift":@"import AnswerKit\n@main struct App { static func main() { print(answer()) } }"};
        }else if([name isEqual:@"Swift mixed"]){
            sources=@{@"App.swift":@"@main struct App { static func main() { print(nativeAnswer()) } }",
                @"Bridging.h":@"int nativeAnswer(void);",
                @"Helper.m":@"int halfAnswer(void){ return 21; }",
                @"Scale.hpp":@"inline int twice(int n){return n*2;}",
                @"Helper.mm":@"#include \"Scale.hpp\"\nextern \"C\" int halfAnswer(void);\nextern \"C\" int nativeAnswer(void){return twice(halfAnswer());}"};
        }else{
            sources=@{@"main.swift":@"print(answer())",@"Value.swift":@"func answer() -> Int { 42 }"};
        }
        NSString *log=BuildSwiftWorkspace(sources,settings,sandbox,self.swiftSDK,YES);
        if(![log hasPrefix:@"PASS:"])return log;
        return DTInspect([sandbox URLByAppendingPathComponent:@"Demo-unsigned.ipa"],sandbox,bundle,NO);
    }
    if([name isEqual:@"SwiftUI compile"] || [name isEqual:@"Swift"] || [name isEqual:@"SwiftUI IPA"]){
        if(!SwiftCompilerPresent())return @"SKIP: Swift compiler";
        if(!SwiftSDKReady(self.swiftSDK))return @"SKIP: Swift SDK";
        BOOL full=[name isEqual:@"SwiftUI IPA"];
        NSString *code=![name isEqual:@"Swift"]?@"import SwiftUI\n@main struct DemoApp: App { var body: some Scene { WindowGroup { Text(\"Test\") } } }":@"public func answer() -> Int { 42 }";
        NSString *log=BuildSwiftWorkspace(@{@"App.swift":code},self.settings,dir,self.swiftSDK,full);
        if(![log hasPrefix:@"PASS:"] || !full)return log;
        NSString *inspect=DTInspect(ipa,dir,bundle,NO);
        return [inspect hasPrefix:@"PASS:"]?log:inspect;
    }
    return DTCheck(NO,@"Unknown test");
}
- (void)finishRun:(NSString *)state {
    self.complete=YES;self.password=nil;self.makeEditor=nil;
    UIApplication.sharedApplication.idleTimerDisabled=self.wasIdleDisabled;
    [NSFileManager.defaultManager removeItemAtURL:self.work error:nullptr];
    self.record[@"state"]=state;self.record[@"current"]=@"";self.record[@"currentStage"]=@"";
    BOOL saved=self.record && DTSave(self.record);
    NSUInteger pass=0,skip=0;
    for(NSDictionary *row in self.results){
        pass+=[row[@"log"] hasPrefix:@"PASS:"];skip+=[row[@"log"] hasPrefix:@"SKIP:"];
    }
    self.status.text=saved?[NSString stringWithFormat:@"%@ · %lu/%lu\nPASS %lu   FAIL %lu   SKIP %lu",
        self.cancelRequested?AIText(@"Остановлено",@"Stopped"):AIText(@"Завершено",@"Finished"),
        (unsigned long)self.results.count,(unsigned long)self.steps.count,(unsigned long)pass,
        (unsigned long)(self.results.count-pass-skip),(unsigned long)skip]:L(@"File operation failed");
    self.share.hidden=!saved;self.stop.enabled=YES;[self.stop setTitle:L(@"Close") forState:UIControlStateNormal];
    if(self.finished)self.finished();self.finished=nil;
}
- (void)nextCheck {
    NSUInteger index=self.results.count;
    if(self.cancelRequested || index==self.steps.count){[self finishRun:self.cancelRequested?@"cancelled":@"finished"];return;}
    if(UIApplication.sharedApplication.applicationState==UIApplicationStateBackground){
        self.cancelRequested=YES;[self finishRun:@"background"];return;
    }
    NSString *name=self.steps[index];self.record[@"current"]=name;self.record[@"currentStage"]=self.stageMap[name];
    if(!DTSave(self.record)){[self finishRun:@"storage-error"];self.status.text=L(@"File operation failed");return;}
    self.status.text=[NSString stringWithFormat:@"%@ · %lu / %lu   %@",self.stageMap[name],(unsigned long)index+1,(unsigned long)self.steps.count,name];
    BOOL ui=[@[@"Editor",@"UIKit",@"SwiftUI"] containsObject:name];
    dispatch_async(ui?dispatch_get_main_queue():dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        @autoreleasepool {
            double start=NSProcessInfo.processInfo.systemUptime,cpu=DTCPU();NSNumber *ram=DTRAM();
            NSString *log=(ui?[self interfaceCheck:name]:[self check:name]) ?: @"FAIL: No result";
            double elapsed=NSProcessInfo.processInfo.systemUptime-start;
            if(![log hasPrefix:@"PASS:"] && ![log hasPrefix:@"SKIP:"] && ![log hasPrefix:@"FAIL:"])log=DTCheck(NO,log);
            log=[log stringByReplacingOccurrencesOfString:NSHomeDirectory() withString:@"<app>"];
            if(log.length>6000)log=[log substringWithRange:[log rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,6000)]];
            NSDictionary *row=@{@"stage":self.stageMap[name],@"test":name,@"ms":@(llround(elapsed*1000)),@"cpuMs":@(llround((DTCPU()-cpu)*1000)),
                                @"ramBefore":ram,@"ramAfter":DTRAM(),@"log":log};
            dispatch_async(dispatch_get_main_queue(),^{
                if([name isEqual:@"Signing"])self.password=nil;
                [self.results addObject:row];self.progress.progress=(float)self.results.count/self.steps.count;
                NSString *summary=[log componentsSeparatedByString:@"\n"].firstObject;
                self.output.text=[self.output.text stringByAppendingFormat:@"%@ · %@ ms\n%@\n\n",[NSString stringWithFormat:@"%@ · %@",self.stageMap[name],name],row[@"ms"],summary];
                [self.output scrollRangeToVisible:NSMakeRange(self.output.text.length,0)];
                [self nextCheck];
            });
        }
    });
}
- (void)startChecks {
    self.wasIdleDisabled=UIApplication.sharedApplication.idleTimerDisabled;
    UIApplication.sharedApplication.idleTimerDisabled=YES;
    NSMutableArray *plan=[NSMutableArray array];
    NSMutableDictionary *map=[NSMutableDictionary dictionary];
    for(NSArray *group in DTStages()){
        for(NSString *test in group[1]){[plan addObject:test];map[test]=group[0];}
        if(!self.fullSuite && [group[0] isEqual:@"0.4.0"])break;
    }
    self.steps=plan;self.stageMap=map;
    self.results=[NSMutableArray array];self.output.text=@"";
    NSFileManager *fm=NSFileManager.defaultManager;
    self.work=DTFile(@"Scratch");
    if([fm fileExistsAtPath:self.work.path] && ![fm removeItemAtURL:self.work error:nullptr]){
        [self finishRun:@"storage-error"];return;
    }
    if(![fm createDirectoryAtURL:self.work withIntermediateDirectories:YES attributes:@{NSFileProtectionKey:NSFileProtectionComplete} error:nullptr]){
        [self finishRun:@"storage-error"];return;
    }
    [DTFolder() setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nullptr];
    for(NSString *name in DTImages())[fm removeItemAtURL:DTFile(name) error:nullptr];
    [fm removeItemAtURL:DTFile(@"ipmlxd-tests.zip") error:nullptr];
    NSDictionary *app=NSBundle.mainBundle.infoDictionary;
    self.record=[@{@"version":app[@"CFBundleShortVersionString"] ?: @"",@"build":app[@"CFBundleVersion"] ?: @"",
      @"ios":UIDevice.currentDevice.systemVersion,@"date":[NSISO8601DateFormatter stringFromDate:NSDate.date timeZone:[NSTimeZone timeZoneForSecondsFromGMT:0] formatOptions:NSISO8601DateFormatWithInternetDateTime],
      @"stageMap":self.stageMap,@"suite":self.fullSuite?@"full":@"0–0.4.0",@"state":@"running",@"results":self.results,@"steps":self.steps} mutableCopy];
    [self nextCheck];
}
@end
