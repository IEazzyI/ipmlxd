#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <llvm-c/Core.h>
#include <llvm-c/IRReader.h>
#include <llvm-c/Analysis.h>
#include <llvm-c/Target.h>
#include <llvm-c/TargetMachine.h>
#include <mach-o/loader.h>
#include <mach/machine.h>
#include <string.h>
#include <stdlib.h>

extern NSString *CompileSource(NSString *, NSURL *, NSInteger, NSString *);
extern NSString *GenerateLinked(NSString *, NSString *, NSURL *);
extern NSString *BuildUIKitIPA(NSString *, NSURL *, NSURL *);
extern BOOL SDKIsValid(NSURL *);

static NSString *Generate(NSString *ir, NSURL *dir) {
    LLVMInitializeAArch64TargetInfo();
    LLVMInitializeAArch64Target();
    LLVMInitializeAArch64TargetMC();
    LLVMInitializeAArch64AsmPrinter();
    LLVMContextRef ctx = LLVMContextCreate();
    LLVMModuleRef mod = nullptr;
    LLVMTargetMachineRef tm = nullptr;
    LLVMTargetRef target = nullptr;
    char *err = nullptr;
    NSString *result = @"Unknown failure";
    const char *triple = "arm64-apple-ios16.0";
    NSData *input = [ir dataUsingEncoding:NSUTF8StringEncoding];
    auto buf = LLVMCreateMemoryBufferWithMemoryRangeCopy((const char *)input.bytes, input.length, "input.ll");
    NSURL *out = [dir URLByAppendingPathComponent:@"output.o"];
    [[NSFileManager defaultManager] removeItemAtURL:out error:nullptr];
    if (LLVMParseIRInContext(ctx, buf, &mod, &err)) goto cleanup;
    if (LLVMVerifyModule(mod, LLVMReturnStatusAction, &err)) goto cleanup;
    // LLVM can allocate an empty message even on success.
    if (err) { LLVMDisposeMessage(err); err = nullptr; }
    LLVMSetTarget(mod, triple);
    if (LLVMGetTargetFromTriple(triple, &target, &err)) goto cleanup;
    tm = LLVMCreateTargetMachine(target, triple, "generic", "", LLVMCodeGenLevelDefault, LLVMRelocPIC, LLVMCodeModelDefault);
    if (!tm) { result = @"Failed to create LLVM target machine"; goto cleanup; }
    {
        auto layout = LLVMCreateTargetDataLayout(tm);
        LLVMSetModuleDataLayout(mod, layout);
        LLVMDisposeTargetData(layout);
    }
    {
        char *path = strdup(out.fileSystemRepresentation);
        int failed = LLVMTargetMachineEmitToFile(tm, mod, path, LLVMObjectFile, &err);
        free(path);
        if (failed) goto cleanup;
    }
    {
        NSData *data = [NSData dataWithContentsOfURL:out];
        struct mach_header_64 h = {};
        if (data.length >= sizeof(h)) [data getBytes:&h length:sizeof(h)];
        BOOL ok = h.magic == MH_MAGIC_64 && h.cputype == CPU_TYPE_ARM64 && h.filetype == MH_OBJECT;
        result = [NSString stringWithFormat:@"%@: ARM64 Mach-O object, %lu bytes\nCPU: 0x%x, filetype: %u\n%@", ok ? @"PASS" : @"FAIL", (unsigned long)data.length, h.cputype, h.filetype, out.path];
    }
cleanup:
    if (err) { if (*err) result = [NSString stringWithUTF8String:err] ?: @"LLVM error"; LLVMDisposeMessage(err); }
    if (tm) LLVMDisposeTargetMachine(tm);
    if (mod) LLVMDisposeModule(mod);
    LLVMContextDispose(ctx);
    [result writeToURL:[dir URLByAppendingPathComponent:@"result.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nullptr];
    return result;
}

@interface Lab : UIViewController <UITextViewDelegate, UIDocumentPickerDelegate>
@property (nonatomic, strong) UITextView *editor;
@property (nonatomic, strong) UITextView *helper;
@property (nonatomic, strong) UITextView *logView;
@property (nonatomic, strong) UISegmentedControl *mode;
@property (nonatomic, strong) NSMutableArray<NSString *> *drafts;
@property (nonatomic, strong) UIButton *runButton;
@property (nonatomic, strong) UIButton *exportButton;
@property (nonatomic, copy) NSArray<NSURL *> *exportFiles;
@property (nonatomic) NSInteger activeMode;
@property (nonatomic, strong) NSLayoutConstraint *equalEditors;
@property (nonatomic, strong) UIButton *sdkButton;
@property (nonatomic, strong) UIButton *projectsButton;
@property (nonatomic, strong) NSURL *sdkURL;
@property (nonatomic, strong) UILabel *helperLabel;
@property (nonatomic, strong) UILabel *sourceLabel;
@end

@implementation Lab
- (UITextView *)codeEditor {
    UITextView *v = [UITextView new];
    v.font = [UIFont monospacedSystemFontOfSize:15 weight:UIFontWeightRegular];
    v.autocorrectionType = UITextAutocorrectionTypeNo;
    v.autocapitalizationType = UITextAutocapitalizationTypeNone;
    v.smartQuotesType = UITextSmartQuotesTypeNo;
    v.smartDashesType = UITextSmartDashesTypeNo;
    v.backgroundColor = UIColor.secondarySystemBackgroundColor;
    v.layer.cornerRadius = 8;
    v.delegate = self;
    return v;
}
- (void)highlight:(UITextView *)view {
    if (view.markedTextRange) return;
    NSTextStorage *storage = view.textStorage;
    NSRange all = NSMakeRange(0, storage.length);
    [storage beginEditing];
    [storage addAttribute:NSForegroundColorAttributeName value:UIColor.labelColor range:all];
    NSRegularExpression *keywords = [NSRegularExpression regularExpressionWithPattern:@"\\b(int|void|char|long|bool|return|if|else|for|while|struct|class|template|typename|constexpr|consteval|auto|const|extern|static|define|i32|i64|ret|add|call|br|entry)\\b" options:0 error:nullptr];
    [keywords enumerateMatchesInString:storage.string options:0 range:all usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
        if (match) [storage addAttribute:NSForegroundColorAttributeName value:UIColor.systemPurpleColor range:match.range];
    }];
    [storage endEditing];
}
- (void)textViewDidChange:(UITextView *)view {
    [self highlight:view];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    UILabel *title = [UILabel new]; title.text = @"ipmlxd / Compiler Lab"; title.font = [UIFont boldSystemFontOfSize:24];
    self.drafts = [@[
        @"define i32 @add(i32 %a, i32 %b) {\nentry:\n  %sum = add i32 %a, %b\n  ret i32 %sum\n}\n",
        @"int add(int a, int b) {\n    return a + b;\n}\n",
        @"template<class T> T twice(T x) { return x + x; }\nint demo(int x) { return twice(x); }\n",
        @"consteval int twice(int x) { return x + x; }\nint demo() { return twice(21); }\n",
        @"extern int helper(int);\nint main(void) { return helper(21); }\n",
        @"#import <UIKit/UIKit.h>\n@interface DemoDelegate : UIResponder <UIApplicationDelegate>\n@property (nonatomic, strong) UIWindow *window;\n@end\n@implementation DemoDelegate\n- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {\n    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];\n    UIViewController *vc = [UIViewController new];\n    vc.view.backgroundColor = UIColor.systemBackgroundColor;\n    UILabel *label = [[UILabel alloc] initWithFrame:vc.view.bounds];\n    label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;\n    label.text = @\"Built on iPhone!\";\n    label.textAlignment = NSTextAlignmentCenter;\n    [vc.view addSubview:label];\n    self.window.rootViewController = vc;\n    [self.window makeKeyAndVisible];\n    return YES;\n}\n@end\nint main(int argc, char **argv) {\n    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(DemoDelegate.class)); }\n}\n"
    ] mutableCopy];
    self.editor = [self codeEditor];
    self.helper = [self codeEditor];
    self.helper.text = @"int helper(int x) { return x * 2; }\n";
    self.mode = [[UISegmentedControl alloc] initWithItems:@[@"IR", @"C17", @"C++17", @"C++20", @"LLD", @"UIKit"]];
    self.mode.selectedSegmentIndex = 1; self.activeMode = 1;
    self.editor.text = self.drafts[1]; self.helper.hidden = YES;
    [self highlight:self.editor]; [self highlight:self.helper];
    [self.mode addTarget:self action:@selector(changeMode:) forControlEvents:UIControlEventValueChanged];
    self.runButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.runButton setTitle:@"Generate ARM64 object" forState:UIControlStateNormal];
    [self.runButton addTarget:self action:@selector(run:) forControlEvents:UIControlEventTouchUpInside];
    self.exportButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.exportButton setTitle:@"Export" forState:UIControlStateNormal]; self.exportButton.enabled = NO;
    [self.exportButton addTarget:self action:@selector(shareFiles:) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[self.runButton,self.exportButton]];
    buttons.axis = UILayoutConstraintAxisHorizontal; buttons.distribution = UIStackViewDistributionFillEqually;
    self.logView = [UITextView new]; self.logView.editable = NO; self.logView.text = @"Ready: C17. No system headers or execution.";
    self.logView.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    self.sdkButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.sdkButton addTarget:self action:@selector(importSDK:) forControlEvents:UIControlEventTouchUpInside];
    NSString *savedSDK = [NSUserDefaults.standardUserDefaults stringForKey:@"SDKDirectory"];
    if (savedSDK) {
        NSURL *root = [self sdkRoot];
        NSURL *candidate = [root URLByAppendingPathComponent:savedSDK isDirectory:YES];
        if (SDKIsValid(candidate)) self.sdkURL = candidate;
    }
    [self.sdkButton setTitle:self.sdkURL ? @"SDK ready / replace" : @"Import SDK" forState:UIControlStateNormal];
    self.projectsButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.projectsButton setTitle:@"Projects" forState:UIControlStateNormal];
    [self.projectsButton addTarget:self action:@selector(projects:) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *tools = [[UIStackView alloc] initWithArrangedSubviews:@[self.sdkButton,self.projectsButton]];
    tools.axis = UILayoutConstraintAxisHorizontal; tools.distribution = UIStackViewDistributionFillEqually;
    self.sourceLabel = [UILabel new]; self.sourceLabel.text = @"main.c"; self.sourceLabel.font = [UIFont systemFontOfSize:12]; self.sourceLabel.hidden = YES;
    self.helperLabel = [UILabel new]; self.helperLabel.text = @"helper.c"; self.helperLabel.font = [UIFont systemFontOfSize:12]; self.helperLabel.hidden = YES;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title,self.mode,tools,self.sourceLabel,self.editor,self.helperLabel,self.helper,buttons,self.logView]];
    stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 10; stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack]; UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:g.topAnchor constant:12],
        [stack.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-12],
        [stack.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:12],
        [stack.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-12],
        [self.logView.heightAnchor constraintEqualToAnchor:stack.heightAnchor multiplier:0.25],
        [self.editor.heightAnchor constraintGreaterThanOrEqualToConstant:60]
    ]];
    self.equalEditors = [self.helper.heightAnchor constraintEqualToAnchor:self.editor.heightAnchor];
}
- (void)changeMode:(UISegmentedControl *)sender {
    self.drafts[self.activeMode] = self.editor.text;
    self.activeMode = sender.selectedSegmentIndex;
    self.editor.text = self.drafts[self.activeMode]; [self highlight:self.editor];
    BOOL link = self.activeMode == 4;
    if (!link) self.equalEditors.active = NO;
    self.helper.hidden = !link; self.sourceLabel.hidden = !link; self.helperLabel.hidden = !link;
    if (link) self.equalEditors.active = YES;
    [self.runButton setTitle:link ? @"Compile + link" : self.activeMode == 5 ? @"Build IPA" : @"Generate ARM64 object" forState:UIControlStateNormal];
    self.logView.text = link ? @"main.c + helper.c: experimental Mach-O link." : self.activeMode == 5 ? (self.sdkURL ? @"Ready: build UIKit IPA locally." : @"Import a device iPhoneOS.sdk folder first.") : @"Ready. Freestanding compilation; no execution.";
    self.exportButton.enabled = NO; self.exportFiles = nil;
}
- (void)run:(UIButton *)sender {
    [self.view endEditing:YES];
    if (self.activeMode == 5 && !SDKIsValid(self.sdkURL)) { self.logView.text = @"FAIL: Import a device iPhoneOS.sdk folder first."; return; }
    self.sdkButton.enabled = NO; self.projectsButton.enabled = NO;
    sender.enabled = NO; self.mode.enabled = NO; self.editor.editable = NO; self.helper.editable = NO;
    self.exportButton.enabled = NO; self.exportFiles = nil;
    NSInteger mode = self.activeMode;
    NSURL *sdk = self.sdkURL;
    NSString *source = [self.editor.text copy], *helper = [self.helper.text copy];
    self.logView.text = @"Compiling locally...";
    NSURL *dir = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] firstObject];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        @autoreleasepool {
            NSString *stem = mode == 1 ? @"output-c" : mode == 2 ? @"output-cpp17" : @"output-cpp20";
            NSString *result = mode == 0 ? Generate(source,dir) : mode == 4 ? GenerateLinked(source,helper,dir) : mode == 5 ? BuildUIKitIPA(source,dir,sdk) : CompileSource(source,dir,mode,stem);
            NSArray<NSString *> *names = mode == 0 ? @[@"output.o",@"result.txt"] : mode == 4 ? @[@"linked.macho",@"link-main.o",@"link-helper.o",@"link-result.txt"] : mode == 5 ? @[@"Demo-unsigned.ipa"] : @[[stem stringByAppendingString:@".o"],[stem stringByAppendingString:@".txt"]];
            NSMutableArray<NSURL *> *files = [NSMutableArray array];
            if ([result hasPrefix:@"PASS:"]) {
                for (NSString *name in names) {
                    NSURL *url = [dir URLByAppendingPathComponent:name];
                    if ([NSFileManager.defaultManager fileExistsAtPath:url.path]) [files addObject:url];
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                self.logView.text = result; sender.enabled = YES; self.mode.enabled = YES;
                self.editor.editable = YES; self.helper.editable = YES; self.sdkButton.enabled = YES; self.projectsButton.enabled = YES;
                self.exportFiles = [files copy]; self.exportButton.enabled = files.count > 0;
            });
        }
    });
}
- (NSURL *)sdkRoot {
    NSURL *base = [[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
    return [base URLByAppendingPathComponent:@"SDKs" isDirectory:YES];
}
- (void)importSDK:(UIButton *)sender {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeFolder] asCopy:NO];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    self.runButton.enabled = NO; self.mode.enabled = NO; self.sdkButton.enabled = NO; self.projectsButton.enabled = NO;
    self.logView.text = @"Importing SDK locally...";
    NSURL *root = [self sdkRoot];
    NSURL *old = self.sdkURL;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        @autoreleasepool {
            BOOL access = [url startAccessingSecurityScopedResource];
            NSFileManager *fm = NSFileManager.defaultManager;
            NSError *error = nil;
            NSURL *dest = [root URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
            __block BOOL ok = NO;
            if ([fm createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:&error]) {
                NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
                __block NSError *copyError = nil;
                [coordinator coordinateReadingItemAtURL:url options:0 error:&error byAccessor:^(NSURL *readURL) {
                    if (SDKIsValid(readURL)) ok = [fm copyItemAtURL:readURL toURL:dest error:&copyError] && SDKIsValid(dest);
                }];
                if (!error) error = copyError;
            }
            if (access) [url stopAccessingSecurityScopedResource];
            if (!ok) [fm removeItemAtURL:dest error:nullptr];
            else {
                [dest setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nullptr];
                if (old && ![old isEqual:dest]) [fm removeItemAtURL:old error:nullptr];
            }
            NSString *message = ok ? @"SDK imported. Choose UIKit and Build IPA." :
                [NSString stringWithFormat:@"FAIL: %@",error.localizedDescription ?: @"Choose an extracted device iPhoneOS.sdk folder with UIKit, Foundation and libSystem.tbd."];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (ok) { self.sdkURL = dest; [NSUserDefaults.standardUserDefaults setObject:dest.lastPathComponent forKey:@"SDKDirectory"]; }
                [self.sdkButton setTitle:self.sdkURL ? @"SDK ready / replace" : @"Import SDK" forState:UIControlStateNormal];
                self.logView.text = message; self.runButton.enabled = YES; self.mode.enabled = YES; self.sdkButton.enabled = YES; self.projectsButton.enabled = YES;
            });
        }
    });
}
- (NSURL *)projectRoot {
    NSURL *docs = [[NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] firstObject];
    return [docs URLByAppendingPathComponent:@"Projects" isDirectory:YES];
}
- (void)projects:(UIButton *)sender {
    [self.view endEditing:YES];
    self.drafts[self.activeMode] = self.editor.text ?: @"";
    NSURL *root = [self projectRoot];
    [NSFileManager.defaultManager createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:nullptr];
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"UIKit projects" message:@"Save or open a local main.m file. Build output is shared by the demo target." preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:@"Save as new project" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        UIAlertController *name = [UIAlertController alertControllerWithTitle:@"Project name" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [name addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = @"MyApp"; }];
        [name addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [name addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSString *value = [name.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!value.length || value.length > 60 || [value containsString:@"/"] || [value isEqualToString:@"."] || [value isEqualToString:@".."]) { self.logView.text = @"FAIL: Invalid project name."; return; }
            NSURL *folder = [root URLByAppendingPathComponent:value isDirectory:YES];
            NSError *err = nil;
            if ([NSFileManager.defaultManager fileExistsAtPath:folder.path]) { self.logView.text = @"FAIL: Project already exists; choose a new name."; return; }
            BOOL ok = [NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:NO attributes:nil error:&err] &&
                [self.drafts[5] writeToURL:[folder URLByAppendingPathComponent:@"main.m"] atomically:YES encoding:NSUTF8StringEncoding error:&err];
            self.logView.text = ok ? [@"Saved project: " stringByAppendingString:value] : [NSString stringWithFormat:@"FAIL: %@",err.localizedDescription];
        }]];
        [self presentViewController:name animated:YES completion:nil];
    }]];
    NSArray<NSURL *> *folders = [NSFileManager.defaultManager contentsOfDirectoryAtURL:root includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nullptr];
    for (NSURL *folder in folders) {
        NSURL *file = [folder URLByAppendingPathComponent:@"main.m"];
        if (![NSFileManager.defaultManager fileExistsAtPath:file.path]) continue;
        [menu addAction:[UIAlertAction actionWithTitle:folder.lastPathComponent style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            NSString *source = [NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nullptr];
            if (!source) { self.logView.text = @"FAIL: Cannot read project."; return; }
            self.mode.selectedSegmentIndex = 5; [self changeMode:self.mode];
            self.editor.text = source; self.drafts[5] = source; [self highlight:self.editor];
            self.logView.text = [@"Opened project: " stringByAppendingString:folder.lastPathComponent];
        }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.sourceView = sender; menu.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:menu animated:YES completion:nil];
}
- (void)shareFiles:(UIButton *)sender {
    if (!self.exportFiles.count) return;
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:self.exportFiles applicationActivities:nil];
    vc.popoverPresentationController.sourceView = sender;
    vc.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:vc animated:YES completion:nil];
}
@end
@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [Lab new]; [self.window makeKeyAndVisible]; return YES;
}
@end
int main(int argc, char **argv) { @autoreleasepool { return UIApplicationMain(argc,argv,nil,NSStringFromClass(AppDelegate.class)); } }
