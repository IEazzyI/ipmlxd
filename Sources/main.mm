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
extern NSString *BuildProjectIPA(NSDictionary<NSString *,NSString *> *, NSDictionary *, NSURL *, NSURL *);
extern NSDictionary *DefaultProjectSettings(void);
extern BOOL ProjectSettingsValid(NSDictionary *);
extern BOOL ProjectFileNameValid(NSString *);
extern BOOL SDKIsValid(NSURL *);
extern NSURL *InstallSDKArchive(NSURL *, NSURL *, NSString **);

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

@interface Lab : UIViewController <UITextViewDelegate, UIDocumentPickerDelegate, NSURLSessionDownloadDelegate>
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
@property (nonatomic, strong) NSURLSession *sdkSession;
@property (nonatomic, strong) NSURLSessionDownloadTask *sdkTask;
@property (nonatomic) BOOL sdkDownloadRejected;
@property (nonatomic) BOOL sdkInstalling;
@property (nonatomic) BOOL sdkAutoAttempted;
@property (nonatomic) BOOL sdkAutomaticDownload;
@property (nonatomic, strong) UIStackView *sdkProgressPanel;
@property (nonatomic, strong) UIProgressView *sdkProgress;
@property (nonatomic, strong) UILabel *sdkProgressLabel;
@property (nonatomic, strong) UIActivityIndicatorView *sdkSpinner;
@property (nonatomic, strong) UILabel *helperLabel;
@property (nonatomic, strong) UILabel *sourceLabel;
@property (nonatomic, strong) NSURL *projectURL;
@property (nonatomic, strong) NSMutableDictionary<NSString *,NSString *> *projectSources;
@property (nonatomic, copy) NSDictionary *projectSettings;
@property (nonatomic, copy) NSString *currentFile;
@property (nonatomic, strong) UIButton *fileButton;
@property (nonatomic, strong) UIButton *settingsButton;
@property (nonatomic, strong) UILabel *projectLabel;
@property (nonatomic, strong) UIStackView *projectBar;
@property (nonatomic, strong) UIButton *findButton;
@property (nonatomic, strong) UIButton *findHelperButton;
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
    v.findInteractionEnabled = YES;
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
- (void)findCode:(UIButton *)sender {
    UITextView *target = sender == self.findHelperButton ? self.helper : self.editor;
    if (!target.editable || target.hidden) return;
    UITextView *other = target == self.editor ? self.helper : self.editor;
    [other.findInteraction dismissFindNavigator];
    [target becomeFirstResponder];
    [target.findInteraction presentFindNavigatorShowingReplace:NO];
}
- (void)closeCodeSearch {
    [self.editor.findInteraction dismissFindNavigator];
    [self.helper.findInteraction dismissFindNavigator];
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
    [self.sdkButton setTitle:self.sdkURL ? @"SDK ready" : @"Import SDK" forState:UIControlStateNormal];
    self.projectsButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.projectsButton setTitle:@"Projects" forState:UIControlStateNormal];
    [self.projectsButton addTarget:self action:@selector(projects:) forControlEvents:UIControlEventTouchUpInside];
    self.findButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.findButton setTitle:@"Find" forState:UIControlStateNormal];
    [self.findButton setImage:[UIImage systemImageNamed:@"magnifyingglass"] forState:UIControlStateNormal];
    self.findButton.accessibilityLabel = @"Find in source code";
    [self.findButton addTarget:self action:@selector(findCode:) forControlEvents:UIControlEventTouchUpInside];
    self.findHelperButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.findHelperButton setTitle:@"Find helper" forState:UIControlStateNormal];
    [self.findHelperButton addTarget:self action:@selector(findCode:) forControlEvents:UIControlEventTouchUpInside];
    self.findHelperButton.hidden = YES;
    UIStackView *tools = [[UIStackView alloc] initWithArrangedSubviews:@[self.sdkButton,self.projectsButton,self.findButton,self.findHelperButton]];
    tools.axis = UILayoutConstraintAxisHorizontal; tools.distribution = UIStackViewDistributionFillEqually;
    self.sdkProgress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.sdkProgress.progressTintColor = UIColor.systemBlueColor;
    self.sdkProgress.trackTintColor = UIColor.systemGray5Color;
    self.sdkProgress.hidden = YES;
    self.sdkProgressLabel = [UILabel new];
    self.sdkProgressLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
    self.sdkProgressLabel.textColor = UIColor.secondaryLabelColor;
    self.sdkProgressLabel.numberOfLines = 2;
    self.sdkSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.sdkSpinner.hidesWhenStopped = YES;
    UIStackView *progressStatus = [[UIStackView alloc] initWithArrangedSubviews:@[self.sdkSpinner,self.sdkProgressLabel]];
    progressStatus.axis = UILayoutConstraintAxisHorizontal;
    progressStatus.alignment = UIStackViewAlignmentCenter;
    progressStatus.spacing = 8;
    self.sdkProgressPanel = [[UIStackView alloc] initWithArrangedSubviews:@[progressStatus,self.sdkProgress]];
    self.sdkProgressPanel.axis = UILayoutConstraintAxisVertical;
    self.sdkProgressPanel.spacing = 6;
    self.sdkProgressPanel.hidden = YES;
    [self.sdkProgressPanel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
    [self.sdkProgressPanel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
    self.projectSources = [@{@"main.m":self.drafts[5]} mutableCopy];
    self.projectSettings = DefaultProjectSettings();
    self.currentFile = @"main.m";
    self.projectLabel = [UILabel new]; self.projectLabel.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightMedium];
    self.projectLabel.text = @"Untitled / main.m"; self.projectLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    self.fileButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.fileButton setTitle:@"Files" forState:UIControlStateNormal];
    [self.fileButton addTarget:self action:@selector(projectFiles:) forControlEvents:UIControlEventTouchUpInside];
    self.settingsButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.settingsButton setTitle:@"Settings" forState:UIControlStateNormal];
    [self.settingsButton addTarget:self action:@selector(editProjectSettings:) forControlEvents:UIControlEventTouchUpInside];
    self.projectBar = [[UIStackView alloc] initWithArrangedSubviews:@[self.projectLabel,self.fileButton,self.settingsButton]];
    self.projectBar.axis=UILayoutConstraintAxisHorizontal; self.projectBar.spacing=10; self.projectBar.alignment=UIStackViewAlignmentCenter;
    [self.projectLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    self.projectBar.hidden=YES;
    self.sourceLabel = [UILabel new]; self.sourceLabel.text = @"main.c"; self.sourceLabel.font = [UIFont systemFontOfSize:12]; self.sourceLabel.hidden = YES;
    self.helperLabel = [UILabel new]; self.helperLabel.text = @"helper.c"; self.helperLabel.font = [UIFont systemFontOfSize:12]; self.helperLabel.hidden = YES;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title,self.mode,tools,self.sdkProgressPanel,self.projectBar,self.sourceLabel,self.editor,self.helperLabel,self.helper,buttons,self.logView]];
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
    [self closeCodeSearch];
    if (self.activeMode==5) {
        [self captureProjectEdit];
        if (![self saveProject]) { sender.selectedSegmentIndex=self.activeMode; return; }
    } else self.drafts[self.activeMode] = self.editor.text;
    self.activeMode = sender.selectedSegmentIndex;
    self.editor.text = self.activeMode==5 ? self.projectSources[self.currentFile] : self.drafts[self.activeMode];
    self.projectBar.hidden = self.activeMode!=5;
    [self updateProjectLabel]; [self highlight:self.editor];
    [self.editor setContentOffset:CGPointMake(0, 0) animated:NO];
    BOOL link = self.activeMode == 4;
    if (!link) self.equalEditors.active = NO;
    self.helper.hidden = !link; self.sourceLabel.hidden = !link; self.helperLabel.hidden = !link;
    self.findHelperButton.hidden = !link;
    if (link) self.equalEditors.active = YES;
    [self.runButton setTitle:link ? @"Compile + link" : self.activeMode == 5 ? @"Build IPA" : @"Generate ARM64 object" forState:UIControlStateNormal];
    self.logView.text = link ? @"main.c + helper.c: experimental Mach-O link." : self.activeMode == 5 ? (self.sdkURL ? @"Ready: build UIKit IPA locally." : @"SDK required. Automatic installation or Import SDK.") : @"Ready. Freestanding compilation; no execution.";
    self.exportButton.enabled = NO; self.exportFiles = nil;
}
- (void)run:(UIButton *)sender {
    [self closeCodeSearch];
    [self.view endEditing:YES];
    if (self.activeMode == 5 && !SDKIsValid(self.sdkURL)) { self.logView.text = @"FAIL: SDK not installed. Tap Import SDK."; return; }
    if (self.activeMode==5) { [self captureProjectEdit]; if (![self saveProject]) return; }
    self.sdkButton.enabled = NO; self.projectsButton.enabled = NO;
    self.fileButton.enabled=NO; self.settingsButton.enabled=NO;
    self.findButton.enabled=NO; self.findHelperButton.enabled=NO;
    sender.enabled = NO; self.mode.enabled = NO; self.editor.editable = NO; self.helper.editable = NO;
    self.exportButton.enabled = NO; self.exportFiles = nil;
    NSInteger mode = self.activeMode;
    NSURL *sdk = self.sdkURL;
    NSDictionary *sources=[self.projectSources copy], *settings=[self.projectSettings copy];
    NSString *source = [self.editor.text copy], *helper = [self.helper.text copy];
    self.logView.text = @"Compiling locally...";
    NSURL *dir = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] firstObject];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        @autoreleasepool {
            NSString *stem = mode == 1 ? @"output-c" : mode == 2 ? @"output-cpp17" : @"output-cpp20";
            NSString *result = mode == 0 ? Generate(source,dir) : mode == 4 ? GenerateLinked(source,helper,dir) : mode == 5 ? BuildProjectIPA(sources,settings,dir,sdk) : CompileSource(source,dir,mode,stem);
            NSArray<NSString *> *names = mode == 0 ? @[@"output.o",@"result.txt"] : mode == 4 ? @[@"linked.macho",@"link-main.o",@"link-helper.o",@"link-result.txt"] : mode == 5 ? @[@"Demo-unsigned.ipa"] : @[[stem stringByAppendingString:@".o"],[stem stringByAppendingString:@".txt"]];
            NSMutableArray<NSURL *> *files = [NSMutableArray array];
            if ([result hasPrefix:@"PASS:"]) {
                for (NSString *name in names) {
                    NSURL *url = [dir URLByAppendingPathComponent:name];
                    if ([NSFileManager.defaultManager fileExistsAtPath:url.path]) [files addObject:url];
                }
            }
            NSURL *logURL=[dir URLByAppendingPathComponent:@"last-build.txt"];
            if ([result writeToURL:logURL atomically:YES encoding:NSUTF8StringEncoding error:nullptr]) [files addObject:logURL];
            dispatch_async(dispatch_get_main_queue(), ^{
                self.fileButton.enabled=YES; self.settingsButton.enabled=YES;
                self.findButton.enabled=YES; self.findHelperButton.enabled=YES;
                self.logView.text = result; [self.logView setContentOffset:CGPointMake(0, 0) animated:NO]; sender.enabled = YES; self.mode.enabled = YES;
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
- (void)showSDKProgress:(NSString *)message fraction:(double)fraction {
    self.sdkProgressPanel.hidden = NO;
    self.sdkProgressLabel.text = message;
    BOOL determinate = fraction >= 0.0;
    self.sdkProgress.hidden = !determinate;
    if (determinate) {
        [self.sdkSpinner stopAnimating];
        [self.sdkProgress setProgress:(float)MIN(1.0,MAX(0.0,fraction)) animated:NO];
    } else {
        [self.sdkSpinner startAnimating];
    }
}
- (void)setSDKBusy:(BOOL)busy {
    self.sdkInstalling = busy;
    if (busy) [self closeCodeSearch];
    self.findButton.enabled = !busy; self.findHelperButton.enabled = !busy;
    if (!busy) {
        [self.sdkSpinner stopAnimating];
        self.sdkProgressPanel.hidden = YES;
        [self.sdkProgress setProgress:0 animated:NO];
    }
    self.runButton.enabled = !busy; self.mode.enabled = !busy;
    self.projectsButton.enabled = !busy;
    self.fileButton.enabled = !busy; self.settingsButton.enabled = !busy;
    self.editor.editable = !busy; self.helper.editable = !busy;
    self.sdkButton.enabled = !busy || self.sdkTask != nil;
    if (busy) self.exportButton.enabled = NO;
    else self.exportButton.enabled = self.exportFiles.count > 0;
    [self.sdkButton setTitle:self.sdkTask ? @"Cancel download" : busy ? @"Installing SDK..." :
        self.sdkURL ? @"SDK ready" : @"Import SDK" forState:UIControlStateNormal];
}
- (void)finishSDK:(NSURL *)installed message:(NSString *)message {
    BOOL failedAutomatic = self.sdkAutomaticDownload && !installed && !self.sdkURL;
    self.sdkAutomaticDownload = NO;
    if (installed) {
        NSURL *old = self.sdkURL;
        self.sdkURL = installed;
        [NSUserDefaults.standardUserDefaults setObject:installed.lastPathComponent forKey:@"SDKDirectory"];
        if (old && ![old isEqual:installed]) [NSFileManager.defaultManager removeItemAtURL:old error:nullptr];
    }
    self.sdkTask = nil;
    [self.sdkSession finishTasksAndInvalidate]; self.sdkSession = nil;
    [self setSDKBusy:NO];
    self.logView.text = message;
    if (failedAutomatic) {
        self.logView.text = [message stringByAppendingString:@"\nImport SDK from Files to continue."];
        if (self.view.window && !self.presentedViewController) {
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"SDK installation failed"
                message:message preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"Later" style:UIAlertActionStyleCancel handler:nil]];
            [alert addAction:[UIAlertAction actionWithTitle:@"Import SDK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                dispatch_async(dispatch_get_main_queue(), ^{ [self showSDKPicker]; });
            }]];
            [self presentViewController:alert animated:YES completion:nil];
        }
    }
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.sdkURL && !self.sdkAutoAttempted && !self.sdkInstalling) {
        self.sdkAutoAttempted = YES;
        [self startAutomaticSDK];
    }
}
- (void)startAutomaticSDK {
    if (self.sdkURL || self.sdkInstalling) return;
    // Third-party distribution endpoint; the SDK itself is never bundled.
    NSURL *url = [NSURL URLWithString:@"https://resources.airnativeextensions.com/ios/iPhoneOS18.4.sdk.zip"];
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.timeoutIntervalForRequest = 60;
    config.timeoutIntervalForResource = 900;
    config.HTTPShouldSetCookies = NO;
    self.sdkAutomaticDownload = YES;
    self.sdkDownloadRejected = NO;
    self.sdkSession = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:NSOperationQueue.mainQueue];
    self.sdkTask = [self.sdkSession downloadTaskWithURL:url];
    [self setSDKBusy:YES];
    [self showSDKProgress:@"Connecting to SDK server..." fraction:-1];
    self.logView.text = @"Automatically downloading iPhoneOS 18.4 SDK (airnativeextensions.com)...";
    [self.sdkTask resume];
}
- (void)showSDKPicker {
    if (self.sdkInstalling) return;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeFolder, UTTypeZIP] asCopy:NO];
    picker.delegate = self; picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)importSDK:(UIButton *)sender {
    if (self.sdkTask) { [self.sdkTask cancel]; return; }
    if (self.sdkInstalling) return;
    [self.view endEditing:YES];
    [self showSDKPicker];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
 willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest *))completionHandler {
    NSURL *url = request.URL;
    BOOL allowed = [url.scheme.lowercaseString isEqualToString:@"https"] && url.host.length && !url.user && !url.password;
    completionHandler(allowed ? request : nil);
}
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task
 didWriteData:(int64_t)bytesWritten totalBytesWritten:(int64_t)total totalBytesExpectedToWrite:(int64_t)expected {
    if (task != self.sdkTask) return;
    if (total > 512LL*1024*1024 || expected > 512LL*1024*1024) {
        self.sdkDownloadRejected = YES; [task cancel]; return;
    }
    double fraction = expected > 0 ? MIN(1.0, MAX(0.0, (double)total / expected)) : -1.0;
    NSString *message = expected > 0 ?
        [NSString stringWithFormat:@"SDK: %.1f / %.1f MiB (%.0f%%)", total/1048576.0, expected/1048576.0, 100.0*fraction] :
        [NSString stringWithFormat:@"Downloading SDK: %.1f MiB", total/1048576.0];
    [self showSDKProgress:message fraction:fraction];
    self.logView.text = message;
}
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)location {
    if (task != self.sdkTask) return;
    NSHTTPURLResponse *response = (NSHTTPURLResponse *)task.response;
    if (![response isKindOfClass:NSHTTPURLResponse.class] || response.statusCode != 200 ||
        ![response.URL.scheme.lowercaseString isEqualToString:@"https"]) {
        [self finishSDK:nil message:@"FAIL: SDK server did not return an HTTPS 200 response."]; return;
    }
    NSURL *temp = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".zip"]]];
    NSError *error = nil;
    if (![NSFileManager.defaultManager moveItemAtURL:location toURL:temp error:&error]) {
        [self finishSDK:nil message:[NSString stringWithFormat:@"FAIL: %@",error.localizedDescription]]; return;
    }
    self.sdkTask = nil; [self setSDKBusy:YES];
    [self showSDKProgress:@"Extracting and validating SDK..." fraction:-1];
    self.logView.text = @"Extracting and validating SDK...";
    NSURL *root = [self sdkRoot];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        @autoreleasepool {
            NSString *reason = nil;
            NSURL *dest = InstallSDKArchive(temp,root,&reason);
            [NSFileManager.defaultManager removeItemAtURL:temp error:nullptr];
            dispatch_async(dispatch_get_main_queue(), ^{
                [self finishSDK:dest message:dest ? @"SDK installed. Choose UIKit and Build IPA." : [NSString stringWithFormat:@"FAIL: %@",reason ?: @"Invalid SDK archive."]];
            });
        }
    });
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (task != self.sdkTask) return;
    NSString *message = self.sdkDownloadRejected ? @"FAIL: SDK archive exceeds 512 MB." :
        [NSString stringWithFormat:@"FAIL: %@",error.localizedDescription ?: @"Download finished without a usable file."];
    [self finishSDK:nil message:message];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url || self.sdkInstalling) return;
    [self setSDKBusy:YES];
    [self showSDKProgress:@"Importing SDK from Files..." fraction:-1];
    self.logView.text = @"Importing SDK locally...";
    NSURL *root = [self sdkRoot];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        @autoreleasepool {
            BOOL access = [url startAccessingSecurityScopedResource];
            NSFileManager *fm = NSFileManager.defaultManager;
            NSError *error = nil;
            __block NSURL *installed = nil;
            __block NSString *reason = nil;
            NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
            [coordinator coordinateReadingItemAtURL:url options:0 error:&error byAccessor:^(NSURL *readURL) {
                NSNumber *folder = nil;
                [readURL getResourceValue:&folder forKey:NSURLIsDirectoryKey error:nullptr];
                if (!folder.boolValue) { NSString *why = nil; installed = InstallSDKArchive(readURL,root,&why); reason = why; return; }
                if (!SDKIsValid(readURL)) { reason = @"Choose a device iPhoneOS SDK folder."; return; }
                NSError *copyError = nil;
                NSURL *dest = [root URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
                if ([fm createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:&copyError] &&
                    [fm copyItemAtURL:readURL toURL:dest error:&copyError] && SDKIsValid(dest)) {
                    [dest setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nullptr]; installed = dest;
                } else { [fm removeItemAtURL:dest error:nullptr]; reason = copyError.localizedDescription ?: @"Invalid SDK after copy."; }
            }];
            if (access) [url stopAccessingSecurityScopedResource];
            NSString *message = installed ? @"SDK installed. Choose UIKit and Build IPA." :
                [NSString stringWithFormat:@"FAIL: %@",reason ?: error.localizedDescription ?: @"Invalid SDK."];
            dispatch_async(dispatch_get_main_queue(), ^{ [self finishSDK:installed message:message]; });
        }
    });
}
- (NSURL *)projectRoot {
    NSURL *docs = [[NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] firstObject];
    return [docs URLByAppendingPathComponent:@"Projects" isDirectory:YES];
}
- (void)captureProjectEdit {
    if (self.activeMode==5 && self.currentFile) self.projectSources[self.currentFile]=self.editor.text ?: @"";
}
- (void)updateProjectLabel {
    self.projectLabel.text=[NSString stringWithFormat:@"%@ / %@",self.projectURL.lastPathComponent ?: @"Untitled",self.currentFile ?: @"main.m"];
}
- (BOOL)saveProject {
    if (!self.projectURL) return YES;
    NSError *error=nil;
    for (NSString *name in self.projectSources) {
        if (!ProjectFileNameValid(name) || ![self.projectSources[name] writeToURL:[self.projectURL URLByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
            self.logView.text=[NSString stringWithFormat:@"FAIL: Save project: %@",error.localizedDescription ?: @"invalid filename"]; return NO;
        }
    }
    NSData *settings=[NSJSONSerialization dataWithJSONObject:self.projectSettings options:NSJSONWritingPrettyPrinted error:&error];
    if (!settings || ![settings writeToURL:[self.projectURL URLByAppendingPathComponent:@"project.json"] options:NSDataWritingAtomic error:&error]) {
        self.logView.text=[NSString stringWithFormat:@"FAIL: Save settings: %@",error.localizedDescription]; return NO;
    }
    return YES;
}
- (void)showProjectFile:(NSString *)name {
    [self closeCodeSearch];
    self.currentFile=name; self.editor.text=self.projectSources[name];
    [self updateProjectLabel]; [self highlight:self.editor]; [self.editor setContentOffset:CGPointMake(0, 0) animated:NO];
    self.exportFiles=nil; self.exportButton.enabled=NO;
}
- (void)projects:(UIButton *)sender {
    [self.view endEditing:YES]; [self captureProjectEdit]; if (![self saveProject]) return;
    NSURL *root=[self projectRoot];
    NSError *error=nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:&error]) { self.logView.text=error.localizedDescription; return; }
    UIAlertController *menu=[UIAlertController alertControllerWithTitle:@"Projects" message:@"Local Objective-C projects" preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:@"Save as new project" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        UIAlertController *name=[UIAlertController alertControllerWithTitle:@"Project name" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [name addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder=@"MyApp"; }];
        [name addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [name addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSString *value=[name.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!value.length || value.length>60 || [value rangeOfString:@"^[A-Za-z0-9_-]+$" options:NSRegularExpressionSearch].location==NSNotFound) { self.logView.text=@"FAIL: Use letters, digits, hyphen or underscore."; return; }
            NSURL *folder=[root URLByAppendingPathComponent:value isDirectory:YES];
            NSError *err=nil;
            if (![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:NO attributes:nil error:&err]) { self.logView.text=[NSString stringWithFormat:@"FAIL: %@",err.localizedDescription]; return; }
            NSURL *old=self.projectURL; self.projectURL=folder;
            if (![self saveProject]) { self.projectURL=old; [NSFileManager.defaultManager removeItemAtURL:folder error:nullptr]; return; }
            [self updateProjectLabel]; self.logView.text=[@"Saved project: " stringByAppendingString:value];
        }]];
        [self presentViewController:name animated:YES completion:nil];
    }]];
    for (NSURL *folder in [NSFileManager.defaultManager contentsOfDirectoryAtURL:root includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nullptr]) {
        if (![NSFileManager.defaultManager fileExistsAtPath:[folder.path stringByAppendingPathComponent:@"main.m"]]) continue;
        [menu addAction:[UIAlertAction actionWithTitle:folder.lastPathComponent style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            NSMutableDictionary *sources=[NSMutableDictionary dictionary];
            for (NSURL *file in [NSFileManager.defaultManager contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nullptr]) {
                if (!ProjectFileNameValid(file.lastPathComponent)) continue;
                NSString *source=[NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nullptr];
                if (!source) { self.logView.text=@"FAIL: Cannot read project file."; return; }
                sources[file.lastPathComponent]=source;
            }
            if (!sources[@"main.m"] || sources.count>100) { self.logView.text=@"FAIL: Invalid project."; return; }
            NSData *data=[NSData dataWithContentsOfURL:[folder URLByAppendingPathComponent:@"project.json"]];
            id settings=data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nullptr] : nil;
            if (settings && (![settings isKindOfClass:NSDictionary.class] || !ProjectSettingsValid(settings))) { self.logView.text=@"FAIL: Invalid project settings."; return; }
            if (self.activeMode!=5) { self.drafts[self.activeMode]=self.editor.text; }
            self.projectURL=folder; self.projectSources=sources; self.projectSettings=settings ?: DefaultProjectSettings();
            self.activeMode=5; self.mode.selectedSegmentIndex=5; self.projectBar.hidden=NO;
            self.equalEditors.active=NO; self.helper.hidden=YES; self.sourceLabel.hidden=YES; self.helperLabel.hidden=YES;
            self.findHelperButton.hidden=YES;
            [self.runButton setTitle:@"Build IPA" forState:UIControlStateNormal];
            [self showProjectFile:@"main.m"]; self.logView.text=[@"Opened project: " stringByAppendingString:folder.lastPathComponent];
        }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.sourceView=sender; menu.popoverPresentationController.sourceRect=sender.bounds;
    [self presentViewController:menu animated:YES completion:nil];
}
- (void)projectFiles:(UIButton *)sender {
    [self.view endEditing:YES]; [self captureProjectEdit]; if (![self saveProject]) return;
    UIAlertController *menu=[UIAlertController alertControllerWithTitle:@"Source files" message:self.projectURL.lastPathComponent ?: @"Untitled" preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:@"Add file (.m / .h)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        UIAlertController *prompt=[UIAlertController alertControllerWithTitle:@"New source file" message:@"Example: Helper.m or Helper.h" preferredStyle:UIAlertControllerStyleAlert];
        [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) { field.autocapitalizationType=UITextAutocapitalizationTypeNone; field.autocorrectionType=UITextAutocorrectionTypeNo; }];
        [prompt addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [prompt addAction:[UIAlertAction actionWithTitle:@"Create" style:UIAlertActionStyleDefault handler:^(UIAlertAction *act) {
            NSString *name=prompt.textFields.firstObject.text;
            BOOL duplicate=NO; for (NSString *old in self.projectSources) if ([old.lowercaseString isEqualToString:name.lowercaseString]) duplicate=YES;
            if (!ProjectFileNameValid(name) || duplicate || self.projectSources.count>=100) { self.logView.text=@"FAIL: Invalid, duplicate or too many files."; return; }
            self.projectSources[name]=@"";
            if (![self saveProject]) { [self.projectSources removeObjectForKey:name]; return; }
            [self showProjectFile:name];
        }]];
        [self presentViewController:prompt animated:YES completion:nil];
    }]];
    for (NSString *name in [[self.projectSources allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        [menu addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self showProjectFile:name]; }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.sourceView=sender; menu.popoverPresentationController.sourceRect=sender.bounds;
    [self presentViewController:menu animated:YES completion:nil];
}
- (void)editProjectSettings:(UIButton *)sender {
    [self.view endEditing:YES]; [self captureProjectEdit];
    UIAlertController *form=[UIAlertController alertControllerWithTitle:@"App settings" message:@"Display name, Bundle ID, version and build" preferredStyle:UIAlertControllerStyleAlert];
    NSArray *keys=@[@"name",@"identifier",@"version",@"build"];
    NSArray *labels=@[@"Display name",@"Bundle identifier",@"Version",@"Build number"];
    for (NSUInteger i=0;i<keys.count;i++) {
        [form addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder=labels[i]; field.text=self.projectSettings[keys[i]]; field.autocorrectionType=UITextAutocorrectionTypeNo; field.autocapitalizationType=UITextAutocapitalizationTypeNone; }];
    }
    [form addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [form addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSMutableDictionary *settings=[NSMutableDictionary dictionary];
        for (NSUInteger i=0;i<keys.count;i++) settings[keys[i]]=[form.textFields[i].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
        if (!ProjectSettingsValid(settings)) { self.logView.text=@"FAIL: Invalid name, Bundle ID, version or build number."; return; }
        self.projectSettings=[settings copy]; if ([self saveProject]) self.logView.text=@"Project settings saved.";
        self.exportFiles=nil; self.exportButton.enabled=NO;
    }]];
    [self presentViewController:form animated:YES completion:nil];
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
