#import <UIKit/UIKit.h>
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

@interface Lab : UIViewController <UITextViewDelegate>
@property (nonatomic, strong) UITextView *editor;
@property (nonatomic, strong) UITextView *helper;
@property (nonatomic, strong) UITextView *logView;
@property (nonatomic, strong) UISegmentedControl *mode;
@property (nonatomic, strong) NSMutableArray<NSString *> *drafts;
@property (nonatomic, strong) UIButton *runButton;
@property (nonatomic, strong) UIButton *exportButton;
@property (nonatomic, copy) NSArray<NSURL *> *exportFiles;
@property (nonatomic) NSInteger activeMode;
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
        @"extern int helper(int);\nint main(void) { return helper(21); }\n"
    ] mutableCopy];
    self.editor = [self codeEditor];
    self.helper = [self codeEditor];
    self.helper.text = @"int helper(int x) { return x * 2; }\n";
    self.mode = [[UISegmentedControl alloc] initWithItems:@[@"IR", @"C17", @"C++17", @"C++20", @"LLD"]];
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
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title,self.mode,self.editor,self.helper,buttons,self.logView]];
    stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 10; stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack]; UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:g.topAnchor constant:12],
        [stack.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-12],
        [stack.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:12],
        [stack.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-12],
        [self.logView.heightAnchor constraintEqualToAnchor:stack.heightAnchor multiplier:0.25],
        [self.helper.heightAnchor constraintGreaterThanOrEqualToConstant:0]
    ]];
    [self.helper setContentHuggingPriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisVertical];
}
- (void)changeMode:(UISegmentedControl *)sender {
    self.drafts[self.activeMode] = self.editor.text;
    self.activeMode = sender.selectedSegmentIndex;
    self.editor.text = self.drafts[self.activeMode]; [self highlight:self.editor];
    BOOL link = self.activeMode == 4;
    self.helper.hidden = !link;
    [self.runButton setTitle:link ? @"Compile + link" : @"Generate ARM64 object" forState:UIControlStateNormal];
    self.logView.text = link ? @"Top: main.c. Bottom: helper.c. Experimental Mach-O link, no system libraries." : @"Ready. Freestanding compilation; no execution.";
    self.exportButton.enabled = NO; self.exportFiles = nil;
}
- (void)run:(UIButton *)sender {
    [self.view endEditing:YES];
    sender.enabled = NO; self.mode.enabled = NO; self.editor.editable = NO; self.helper.editable = NO;
    self.exportButton.enabled = NO; self.exportFiles = nil;
    NSInteger mode = self.activeMode;
    NSString *source = [self.editor.text copy], *helper = [self.helper.text copy];
    self.logView.text = @"Compiling locally...";
    NSURL *dir = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] firstObject];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        @autoreleasepool {
            NSString *stem = mode == 1 ? @"output-c" : mode == 2 ? @"output-cpp17" : @"output-cpp20";
            NSString *result = mode == 0 ? Generate(source,dir) : mode == 4 ? GenerateLinked(source,helper,dir) : CompileSource(source,dir,mode,stem);
            NSArray<NSString *> *names = mode == 0 ? @[@"output.o",@"result.txt"] : mode == 4 ? @[@"linked.macho",@"link-main.o",@"link-helper.o",@"link-result.txt"] : @[[stem stringByAppendingString:@".o"],[stem stringByAppendingString:@".txt"]];
            NSMutableArray<NSURL *> *files = [NSMutableArray array];
            if ([result hasPrefix:@"PASS:"]) {
                for (NSString *name in names) {
                    NSURL *url = [dir URLByAppendingPathComponent:name];
                    if ([NSFileManager.defaultManager fileExistsAtPath:url.path]) [files addObject:url];
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                self.logView.text = result; sender.enabled = YES; self.mode.enabled = YES;
                self.editor.editable = YES; self.helper.editable = YES;
                self.exportFiles = [files copy]; self.exportButton.enabled = files.count > 0;
            });
        }
    });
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
