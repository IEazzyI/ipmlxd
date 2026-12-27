// Included inside Lab. Release intent is passed to a single build, never persisted.
- (void)prepareRelease:(BOOL)sign {
    if(!self.runButton.enabled || !self.editor.editable || self.sdkInstalling || self.signingBusy ||
       ![self hasAppBuildMode] || self.aiBuildCompletion || self.mcpBuildCompletion)return;
    if(self.activeMode==5)[self captureProjectEdit];else [self captureSwiftEdit];
    NSMutableDictionary *settings=[[self currentAppSettings] mutableCopy];
    if(sign){
        NSString *reason=nil;
        if(!SigningData(@"p12") || !SigningData(@"profile")){
            [self signingMessage:L(@"Import certificate and profile first.")];return;
        }
        NSDictionary *profile=SigningProfileInfo(SigningData(@"profile"),&reason);
        if(!profile){[self signingMessage:reason];return;}
        NSString *pattern=profile[@"Entitlements"][@"application-identifier"];
        if(![pattern isKindOfClass:NSString.class] || [pattern rangeOfString:@"."].location==NSNotFound){
            [self signingMessage:AIText(@"Некорректный профиль",@"Invalid profile")];return;
        }
        NSString *bundle=[pattern substringFromIndex:[pattern rangeOfString:@"."].location+1];
        if(!([bundle hasSuffix:@"*"] ? [settings[@"identifier"] hasPrefix:[bundle substringToIndex:bundle.length-1]] : [bundle isEqual:settings[@"identifier"]])){
            [self signingMessage:AIText(@"Профиль не подходит для Bundle ID проекта",@"Profile does not match the project Bundle ID")];return;
        }
    }
    settings[@"configuration"]=@"Release";
    if([self applyProjectSettings:settings])[self run:self.runButton signAfter:sign];
}
- (void)exportSamples:(UIButton *)sender {
    if(!self.processSamples.count)return;
    NSString *csv=[@"uptime_seconds,cpu_percent,resident_bytes\n" stringByAppendingString:[self.processSamples componentsJoinedByString:@"\n"]];
    NSURL *file=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".csv"]]];
    if(![csv writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:nullptr]){
        [self fileNotice:L(@"File operation failed")];return;
    }
    UIActivityViewController *share=[[UIActivityViewController alloc] initWithActivityItems:@[file] applicationActivities:nil];
    share.popoverPresentationController.sourceView=sender;
    share.popoverPresentationController.sourceRect=sender.bounds;
    share.completionWithItemsHandler=^(UIActivityType type,BOOL done,NSArray *items,NSError *error){
        [NSFileManager.defaultManager removeItemAtURL:file error:nullptr];
    };
    [self presentViewController:share animated:YES completion:nil];
}
- (NSArray *)consumersOfPackage:(NSString *)name {
    [self captureSwiftEdit];
    NSDictionary *settings=[self swiftSettings],*packages=settings[@"swiftPackages"];
    NSMutableArray *users=[NSMutableArray array];
    if([SwiftPackageImports([self swiftFiles],packages,@"") containsObject:name])[users addObject:@"Demo"];
    for(NSString *module in packages)
        if([SwiftModuleEdges(packages,settings[@"swiftExtras"],module) containsObject:name])[users addObject:module];
    return [users sortedArrayUsingSelector:@selector(compare:)];
}
- (void)releaseRows:(BOOL)ready {
    __weak Lab *weak=self;
    BOOL enabled=ready && [self hasAppBuildMode];
    [self appendPreferenceSection:AIText(@"Подготовка релиза",@"Release tools")];
    [self appendPreference:AIText(@"Собрать Release",@"Build Release") value:nil icon:@"hammer" enabled:enabled action:^(UIButton *b){[weak prepareRelease:NO];}];
    [self appendPreference:AIText(@"Собрать Release и подписать",@"Build Release and sign") value:nil icon:@"signature" enabled:enabled action:^(UIButton *b){[weak prepareRelease:YES];}];
    [self appendPreference:self.monitorTimer?AIText(@"Остановить запись CPU и ОЗУ",@"Stop CPU and RAM recording"):AIText(@"Записать CPU и ОЗУ",@"Record CPU and RAM") value:@"1 Hz" icon:@"waveform.path.ecg" enabled:YES action:^(UIButton *b){[weak toggleMonitor];[weak reloadPreferences];}];
    [self appendPreference:AIText(@"Экспорт замеров",@"Export samples") value:@"CSV" icon:@"chart.xyaxis.line" enabled:self.processSamples.count>0 action:^(UIButton *b){[weak exportSamples:b];}];
}
