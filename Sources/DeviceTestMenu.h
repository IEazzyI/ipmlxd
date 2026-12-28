// Included inside Lab. Test mode never loads a user project or changes its build output.
- (BOOL)canStartDeviceTests {
    return self.editor.editable && self.runButton.enabled && !self.sdkInstalling &&
        !self.signingBusy && !self.objectiveCChecking && !self.liveObjectiveCChecking &&
        !self.sdkTask && !self.mcpSession && !self.aiBuildCompletion && !self.mcpBuildCompletion;
}
- (void)beginDeviceTests:(NSString *)password full:(BOOL)full {
    if(self.presentedViewController){
        __weak Lab *owner=self;
        id<UIViewControllerTransitionCoordinator> transition=self.presentedViewController.transitionCoordinator;
        if(transition && [transition animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> ctx){
            if(!ctx.isCancelled && !owner.presentedViewController)[owner beginDeviceTests:password full:full];
        }])return;
        dispatch_async(dispatch_get_main_queue(),^{if(!owner.presentedViewController)[owner beginDeviceTests:password full:full];});
        return;
    }
    if(![self canStartDeviceTests]){[self fileNotice:AIText(@"IDE занята",@"IDE busy")];return;}
    DeviceTests *tests=[DeviceTests new];
    tests.modalPresentationStyle=UIModalPresentationFullScreen;
    tests.fullSuite=full;tests.sdk=self.sdkURL;tests.swiftSDK=[self activeSwiftSDK];
    NSMutableDictionary *settings=[DefaultProjectSettings() mutableCopy];
    settings[@"configuration"]=@"Release";
    if(password){
        NSDictionary *profile=SigningProfileInfo(SigningData(@"profile"),nullptr);
        id pattern=profile[@"Entitlements"][@"application-identifier"];
        if([pattern isKindOfClass:NSString.class]){
            NSString *identifier=pattern;
            NSRange dot=[identifier rangeOfString:@"."];
            if(dot.location!=NSNotFound){
                identifier=[identifier substringFromIndex:NSMaxRange(dot)];
                if([identifier hasSuffix:@".*"])identifier=[[identifier substringToIndex:identifier.length-1] stringByAppendingString:@"ipmlxdtest"];
                if(![identifier isEqual:@"*"]){
                    NSMutableDictionary *candidate=[settings mutableCopy];candidate[@"identifier"]=identifier;
                    if(ProjectSettingsValid(candidate))settings=candidate;
                }
            }
        }
    }
    tests.password=password;tests.settings=[settings copy];
    __weak Lab *weak=self;
    tests.makeEditor=^CodeView *{
        __attribute__((objc_precise_lifetime)) Lab *probe=[Lab new];probe.activeMode=1;probe.syntaxHighlighting=YES;
        CodeView *editor=(CodeView *)[probe codeEditor];probe.editor=editor;
        editor.frame=CGRectMake(0,0,350,300);editor.text=@"";
        UIButton *key=(UIButton *)DTFind(editor.toolPanel,@"(");
        if(![key isKindOfClass:UIButton.class])return (CodeView *)nil;
        [key sendActionsForControlEvents:UIControlEventTouchUpInside];
        if(![editor.text isEqual:@"()"] || editor.selectedRange.location!=1)return (CodeView *)nil;
        // Build 47 crashed here with no secondary editor. Exercise both paths.
        [probe highlight:probe.helper];
        editor.text=@"int answer;";
        [probe textViewDidChange:editor];
        UIColor *color=[editor.textStorage attribute:NSForegroundColorAttributeName atIndex:0 effectiveRange:nullptr];
        if(![color isEqual:UIColor.systemPurpleColor])return (CodeView *)nil;
        editor.delegate=nil;return editor;
    };
    tests.finished=^{[weak setSDKBusy:NO];};
    [self.view endEditing:YES];[self setSDKBusy:YES];
    [self presentViewController:tests animated:YES completion:^{[tests startChecks];}];
}
- (void)confirmDeviceTests:(BOOL)full {
    if(![self canStartDeviceTests]){
        [self fileNotice:AIText(@"Завершите текущую операцию и отключите MCP.",@"Finish other operations and disconnect MCP.")];return;
    }
    BOOL signing=full && SigningData(@"p12").length && SigningData(@"profile").length && SDKIsValid(self.sdkURL);
    NSString *message=AIText(@"Временный проект. Оставьте приложение открытым. Предыдущий отчёт будет заменён. ZIP содержит логи и снимки тестовых экранов. Ничего не отправляется автоматически.",
        @"Keep the app open. A temporary project will replace the previous test report. The ZIP contains logs and test previews. Nothing is sent automatically.");
    if(!full)message=AIText(@"Редактор, файлы, LLVM, C/C++, Objective-C, UIKit, Swift и SwiftUI. Временные IPA без установки и подписи. Оставьте приложение открытым. Предыдущий отчёт заменится.",@"Editor, files, LLVM, C/C++, Objective-C, UIKit, Swift and SwiftUI. Temporary IPAs without installation or signing. Keep the app open. Replaces the previous report.");
    if(signing)message=[message stringByAppendingString:AIText(@"\nПодпись использует ваш профиль только для временного IPA. Без установки.",
        @"\nOptional signing uses your profile for a temporary IPA. Nothing is installed.")];
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:(full?AIText(@"Полное тестирование",@"Full self-test"):AIText(@"Этапы 0–0.4.0",@"Stages 0–0.4.0")) message:message preferredStyle:UIAlertControllerStyleAlert];
    __weak Lab *weak=self;
    [alert addAction:[UIAlertAction actionWithTitle:signing?AIText(@"Без подписи",@"Skip signing"):AIText(@"Начать",@"Start") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){
        [weak beginDeviceTests:nil full:full];
    }]];
    if(signing)[alert addAction:[UIAlertAction actionWithTitle:AIText(@"С подписью",@"Include signing") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){
        [weak askSigningPassword:^(NSString *password){[weak beginDeviceTests:password full:full];}];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:L(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)probeImportedProject:(NSDictionary *)project title:(NSString *)title swift:(BOOL)swift {
    if(self.sdkInstalling || !self.editor.editable)return;
    NSURL *sdk=swift?[self activeSwiftSDK]:self.sdkURL;
    if(!sdk || (swift && !SwiftSDKReady(sdk))){[self fileNotice:AIText(@"Установите SDK для выбранного проекта.",@"Install the SDK for this project.")];return;}
    NSDictionary *plan=project[@"dependencyPlan"];
    if([plan[@"needs"] count] || [plan[@"remote"] count]){
        NSMutableArray *lines=[NSMutableArray array];
        for(NSArray *need in plan[@"needs"])[lines addObject:[need componentsJoinedByString:@" "]];
        for(NSString *key in plan[@"remote"])[lines addObject:plan[@"remote"][key][0]];
        [lines addObject:AIText(@"Включая вложенные пакеты GitHub и GitLab. Копия проекта будет удалена после проверки.",@"Includes transitive GitHub and GitLab dependencies. The temporary project is removed afterwards.")];
        UIAlertController *ask=[UIAlertController alertControllerWithTitle:AIText(@"Загрузить зависимости для проверки?",@"Download test dependencies?") message:[lines componentsJoinedByString:@"\n"] preferredStyle:UIAlertControllerStyleAlert];
        [ask addAction:[UIAlertAction actionWithTitle:L(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        [ask addAction:[UIAlertAction actionWithTitle:AIText(@"Загрузить",@"Download") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            [self runImportedProject:project title:title swift:swift sdk:sdk];
        }]];
        [self presentViewController:ask animated:YES completion:nil];return;
    }
    [self runImportedProject:project title:title swift:swift sdk:sdk];
}
- (void)runImportedProject:(NSDictionary *)project title:(NSString *)title swift:(BOOL)swift sdk:(NSURL *)sdk {
    if(![self canStartDeviceTests])return;
    NSDictionary *sources=project[@"sources"],*plan=project[@"dependencyPlan"];
    NSMutableDictionary *settings=[project[@"settings"] mutableCopy];
    NSURL *work=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    [self setSDKBusy:YES];
    [self selectWorkspaceTab:2];
    self.logView.text=AIText(@"Проверяю сборку проекта во временной папке…",@"Checking build in a temporary directory…");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        NSFileManager *fm=NSFileManager.defaultManager;
        NSError *error=nil;
        NSString *log=nil;
        if(plan){
            NSString *why=nil;
            NSDictionary *resolved=PMResolve(plan,^NSData *(NSString *url,NSUInteger limit){return PMFetch(url,limit);},&why);
            if(!resolved)log=[@"FAIL: " stringByAppendingString:why ?: @"SwiftPM"];
            else{
                settings[@"swiftPackages"]=resolved[@"modules"];
                settings[@"swiftAssets"]=resolved[@"assets"];
                settings[@"swiftExtras"]=resolved[@"extras"];
                settings[@"swiftGraph"]=resolved[@"graph"];
                if(!SwiftPackagesValid(resolved[@"modules"],resolved[@"extras"]))log=@"FAIL: Invalid SwiftPM modules";
                for(NSString *product in resolved[@"products"])
                    if(!SwiftProductModules(resolved[@"modules"],resolved[@"extras"],product).count)
                        log=[@"FAIL: Missing SwiftPM product " stringByAppendingString:product];
            }
        }
        if(!log && [fm createDirectoryAtURL:work withIntermediateDirectories:NO attributes:nil error:&error]){
            log=swift?BuildSwiftWorkspace(sources,settings,work,sdk,YES):BuildProjectIPA(sources,settings,work,sdk);
            if([log hasPrefix:@"PASS:"]){
                NSString *check=DTInspect([work URLByAppendingPathComponent:@"Demo-unsigned.ipa"],work,settings[@"identifier"],NO);
                if(![check hasPrefix:@"PASS:"])log=check;
            }
            [fm removeItemAtURL:work error:nullptr];
        }
        NSString *report=[NSString stringWithFormat:@"%@ · %lu %@ · %lu %@\n%@\n%@",title,(unsigned long)sources.count,AIText(@"файлов",@"files"),(unsigned long)[settings[@"xcodeAssets"] count],AIText(@"ресурсов",@"assets"),log ?: error.localizedDescription ?: @"FAIL",project[@"notes"] ?: @""];
        dispatch_async(dispatch_get_main_queue(),^{
            [self setSDKBusy:NO];
            self.logView.text=report;
            [self selectWorkspaceTab:2];
            [self fileNotice:report];
        });
    });
}
- (void)deviceTestRows:(BOOL)ready {
    __weak Lab *weak=self;
    [self appendPreferenceSection:AIText(@"Диагностика",@"Diagnostics")];
    [self appendPreference:AIText(@"Этапы 0–0.4.0",@"Stages 0–0.4.0") value:nil icon:@"list.number" enabled:ready action:^(UIButton *b){[weak confirmDeviceTests:NO];}];
    [self appendPreference:AIText(@"Полное тестирование",@"Full self-test") value:nil icon:@"checklist" enabled:ready action:^(UIButton *b){[weak confirmDeviceTests:YES];}];
    [self appendPreference:AIText(@"Проверить проект Xcode из ZIP",@"Check Xcode project ZIP") value:@"IPA" icon:@"archivebox" enabled:ready action:^(UIButton *b){[weak pickProjectFile:12];}];
    NSDictionary *last=DTLast();if(!last)return;
    NSString *title=[last[@"current"] length]?AIText(@"Прерванный тест",@"Interrupted test"):AIText(@"Последний отчёт",@"Last report");
    [self appendPreference:title value:[last[@"current"] length]?last[@"current"]:@"ZIP" icon:@"square.and.arrow.up" enabled:ready action:^(UIButton *b){
        NSURL *archive=DTArchive();if(!archive){[weak fileNotice:L(@"ZIP export failed")];return;}
        UIActivityViewController *sheet=[[UIActivityViewController alloc] initWithActivityItems:@[archive] applicationActivities:nil];
        sheet.popoverPresentationController.sourceView=b;sheet.popoverPresentationController.sourceRect=b.bounds;
        [weak presentViewController:sheet animated:YES completion:nil];
    }];
}
