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

extern NSString *GenerateC(NSString *source, NSURL *dir);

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

@interface Lab : UIViewController
@property (nonatomic, strong) UITextView *editor;
@property (nonatomic, strong) UITextView *logView;
@property (nonatomic, strong) UISegmentedControl *mode;
@property (nonatomic, copy) NSString *irDraft;
@property (nonatomic, copy) NSString *cDraft;
@property (nonatomic) NSInteger activeMode;
@end
@implementation Lab
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    UILabel *title = [UILabel new]; title.text = @"ipmlxd / Compiler Lab"; title.font = [UIFont boldSystemFontOfSize:24];
    self.editor = [UITextView new]; self.editor.font = [UIFont monospacedSystemFontOfSize:15 weight:UIFontWeightRegular];
    self.editor.autocorrectionType = UITextAutocorrectionTypeNo;
    self.editor.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.editor.smartQuotesType = UITextSmartQuotesTypeNo;
    self.editor.smartDashesType = UITextSmartDashesTypeNo;
    self.irDraft = @"define i32 @add(i32 %a, i32 %b) {\nentry:\n  %sum = add i32 %a, %b\n  ret i32 %sum\n}\n";
    self.cDraft = @"int add(int a, int b) {\n    return a + b;\n}\n";
    self.mode = [[UISegmentedControl alloc] initWithItems:@[@"LLVM IR", @"C17 / Clang"]];
    self.mode.selectedSegmentIndex = 1; self.activeMode = 1;
    self.editor.text = self.cDraft;
    [self.mode addTarget:self action:@selector(changeMode:) forControlEvents:UIControlEventValueChanged];
    UIButton *run = [UIButton buttonWithType:UIButtonTypeSystem]; [run setTitle:@"Generate ARM64 object" forState:UIControlStateNormal]; [run addTarget:self action:@selector(run:) forControlEvents:UIControlEventTouchUpInside];
    self.logView = [UITextView new]; self.logView.editable = NO; self.logView.text = @"Ready: C17 without system headers. No JIT.";
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title,self.mode,self.editor,run,self.logView]];
    stack.axis = UILayoutConstraintAxisVertical; stack.spacing = 12; stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack]; UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[[stack.topAnchor constraintEqualToAnchor:g.topAnchor constant:16],[stack.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-16],[stack.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],[stack.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],[self.editor.heightAnchor constraintEqualToAnchor:self.logView.heightAnchor]]];
}
- (void)changeMode:(UISegmentedControl *)sender {
    if (self.activeMode == 0) self.irDraft = self.editor.text;
    else self.cDraft = self.editor.text;
    self.activeMode = sender.selectedSegmentIndex;
    self.editor.text = self.activeMode == 0 ? self.irDraft : self.cDraft;
    self.logView.text = self.activeMode == 0 ? @"Ready: LLVM IR." : @"Ready: C17 without system headers.";
}
- (void)run:(UIButton *)sender {
    [self.editor resignFirstResponder];
    sender.enabled = NO; self.mode.enabled = NO; self.editor.editable = NO;
    BOOL useC = self.activeMode == 1;
    NSString *ir = [self.editor.text copy]; self.logView.text = @"Compiling locally...";
    NSURL *dir = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] firstObject];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        NSString *result = useC ? GenerateC(ir,dir) : Generate(ir,dir);
        dispatch_async(dispatch_get_main_queue(), ^{ self.logView.text = result; sender.enabled = YES; self.mode.enabled = YES; self.editor.editable = YES; });
    });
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
