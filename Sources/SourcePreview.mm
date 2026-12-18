#import <UIKit/UIKit.h>

// Interactive source preview: native UIKit controls and a bounded simulation.
// Never evaluates source, invokes user selectors, loads code or accesses real
// files, credentials, network, permissions or signing APIs on behalf of source.
static NSArray<NSTextCheckingResult *> *Matches(NSString *text, NSString *pattern) {
    if(!text.length || !pattern.length)return @[];
    NSRegularExpression *re=[NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nullptr];
    return re ? [re matchesInString:text options:0 range:NSMakeRange(0,text.length)] : @[];
}
static NSString *Capture(NSString *source,NSTextCheckingResult *m,NSUInteger i) {
    NSRange r=[m rangeAtIndex:i];return r.location!=NSNotFound ? [source substringWithRange:r] : @"";
}
static NSString *Literal(NSString *s) {
    // Deliberately only literal strings, not interpolation or format expressions.
    return [[s stringByReplacingOccurrencesOfString:@"\\n" withString:@"\n"] stringByReplacingOccurrencesOfString:@"\\\"" withString:@"\""];
}
static UILabel *Label(NSString *text,CGFloat size,UIFontWeight weight) {
    UILabel *label=[UILabel new];label.text=text;label.numberOfLines=0;label.font=[UIFont systemFontOfSize:size weight:weight];return label;
}
static UIColor *Color(NSString *name) {
    return (@{@"systemBlueColor":UIColor.systemBlueColor,@"systemGreenColor":UIColor.systemGreenColor,@"systemRedColor":UIColor.systemRedColor,
      @"systemPurpleColor":UIColor.systemPurpleColor,@"systemOrangeColor":UIColor.systemOrangeColor,@"systemBackgroundColor":UIColor.systemBackgroundColor,
      @"systemGroupedBackgroundColor":UIColor.systemGroupedBackgroundColor,@"secondarySystemBackgroundColor":UIColor.secondarySystemBackgroundColor,
      @"labelColor":UIColor.labelColor,@"secondaryLabelColor":UIColor.secondaryLabelColor,@"whiteColor":UIColor.whiteColor,@"blackColor":UIColor.blackColor,@"clearColor":UIColor.clearColor})[name];
}

// Extract a method body without running code; braces inside strings and comments
// are not structural. Preserve offsets while masking comments.
static NSString *WithoutComments(NSString *source) {
    NSMutableString *out=[source mutableCopy];
    unichar quote=0;
    for(NSUInteger i=0;i<source.length;i++){
        unichar c=[source characterAtIndex:i],n=i+1<source.length?[source characterAtIndex:i+1]:0;
        if(quote){if(c=='\\' && i+1<source.length){i++;continue;}if(c==quote)quote=0;continue;}
        if(c=='"' || c=='\''){quote=c;continue;}
        if(c=='/' && (n=='/' || n=='*')){
            NSUInteger start=i;BOOL line=n=='/';i+=2;
            while(i<source.length){
                unichar x=[source characterAtIndex:i];
                if(line && (x=='\n' || x=='\r'))break;
                if(!line && x=='*' && i+1<source.length && [source characterAtIndex:i+1]=='/'){i+=2;break;}
                i++;
            }
            for(NSUInteger j=start;j<i;j++){
                unichar x=[source characterAtIndex:j];
                if(x!='\n' && x!='\r')[out replaceCharactersInRange:NSMakeRange(j,1) withString:@" "];
            }
            if(i) i--;
        }
    }
    return out;
}
static NSString *MethodBody(NSString *source,NSTextCheckingResult *signature) {
    if(!signature)return nil;
    NSUInteger start=NSMaxRange(signature.range),depth=1;unichar quote=0;
    for(NSUInteger i=start;i<source.length;i++){
        unichar c=[source characterAtIndex:i];
        if(quote){if(c=='\\' && i+1<source.length){i++;continue;}if(c==quote)quote=0;continue;}
        if(c=='"' || c=='\''){quote=c;continue;}
        if(c=='{')depth++;
        if(c=='}' && --depth==0)return [source substringWithRange:NSMakeRange(start,i-start)];
    }
    return nil;
}
static NSString *LayoutSource(NSString *source) {
    source=WithoutComments(source);
    NSMutableString *layout=[NSMutableString string];
    for(NSString *method in @[@"loadView",@"viewDidLoad"]){
        NSString *pattern=[NSString stringWithFormat:@"(?m)^\\s*-\\s*\\(\\s*void\\s*\\)\\s*%@\\s*\\{",method];
        NSString *body=MethodBody(source,Matches(source,pattern).firstObject);
        if(body)[layout appendFormat:@"%@\n",body];
    }
    if(!layout.length)return source;
    // Recognize literal calls of simple button factory helpers such as
    // [self addButton:@"Title" action:@selector(tap)]. Inspect the helper's
    // body, not its name; never invoke its selector or execute its contents.
    NSString *callPattern=@"\\[\\s*self\\s+(\\w+)\\s*:\\s*(@\"(?:\\\\.|[^\"\\\\])*\")\\s+(\\w+)\\s*:\\s*@selector\\s*\\(\\s*(\\w+:?)\\s*\\)\\s*\\]";
    NSArray<NSTextCheckingResult *> *calls=Matches(layout,callPattern);
    NSUInteger expanded=0;
    for(NSTextCheckingResult *call in [calls reverseObjectEnumerator]){
        if(expanded>=24)break;
        NSString *first=Capture(layout,call,1),*literal=Capture(layout,call,2),*second=Capture(layout,call,3);
        NSString *sig=[NSString stringWithFormat:@"(?m)^\\s*-\\s*\\(\\s*void\\s*\\)\\s*%@\\s*:\\s*\\(\\s*NSString\\s*\\*\\s*\\)\\s*(\\w+)\\s+%@\\s*:\\s*\\(\\s*SEL\\s*\\)\\s*(\\w+)\\s*\\{",first,second];
        NSTextCheckingResult *definition=Matches(source,sig).firstObject;
        NSString *body=MethodBody(source,definition);
        if(!body || body.length>12000)continue;
        NSString *param=Capture(source,definition,1),*actionParam=Capture(source,definition,2);
        NSArray *buttons=Matches(body,@"\\bUIButton\\s*\\*\\s*(\\w+)\\s*=");
        if(buttons.count!=1)continue;
        NSString *var=Capture(body,buttons.firstObject,1);
        NSString *titlePattern=[NSString stringWithFormat:@"(\\[\\s*%@\\s+setTitle:\\s*)%@\\b",var,param];
        NSTextCheckingResult *title=Matches(body,titlePattern).firstObject;
        if(!title)continue;
        NSMutableString *copy=[body mutableCopy];
        [copy replaceCharactersInRange:title.range withString:[Capture(body,title,1) stringByAppendingString:literal]];
        NSString *actionPattern=[NSString stringWithFormat:@"(action:\\s*)%@\\b",actionParam];
        NSTextCheckingResult *actionHit=Matches(copy,actionPattern).firstObject;
        if(actionHit)[copy replaceCharactersInRange:actionHit.range withString:[NSString stringWithFormat:@"%@@selector(%@)",Capture(copy,actionHit,1),Capture(layout,call,4)]];
        NSString *unique=[NSString stringWithFormat:@"ipmlxdPreviewButton%lu",(unsigned long)expanded++];
        NSString *token=[NSString stringWithFormat:@"\\b%@\\b",var];
        NSString *replaced=[copy stringByReplacingOccurrencesOfString:token withString:unique options:NSRegularExpressionSearch range:NSMakeRange(0,copy.length)];
        [layout replaceCharactersInRange:call.range withString:replaced];
    }
    return layout;
}


@interface IPMLXDPreviewSurface : UIView
@property(nonatomic,strong) NSMutableDictionary<NSString *,UIView *> *controls;
@property(nonatomic,copy) NSString *originalSource;
@property(nonatomic,assign) BOOL russian;
@property(nonatomic,strong) UILabel *feedback;
@end
@implementation IPMLXDPreviewSurface
@end

static NSString *MethodForSelector(NSString *source,NSString *selector) {
    if(!selector.length)return nil;
    NSString *name=[selector componentsSeparatedByString:@":"].firstObject;
    NSString *pattern=[NSString stringWithFormat:@"(?m)^\\s*-\\s*\\([^)]*\\)\\s*%@\\s*(?:\\s*\\{|:\\s*\\([^)]*\\)\\s*\\w+\\s*\\{)",[NSRegularExpression escapedPatternForString:name]];
    return MethodBody(source,Matches(source,pattern).firstObject);
}
static UIViewController *PreviewPresenter(UIView *v) {
    UIResponder *r=v;
    while(r && ![r isKindOfClass:UIViewController.class])r=r.nextResponder;
    UIViewController *vc=(UIViewController *)r;
    return vc && vc.view.window && !vc.presentedViewController ? vc:nil;
}
static void Feedback(IPMLXDPreviewSurface *surface,NSString *message) {
    surface.feedback.text=message;
    surface.feedback.hidden=!message.length;
}
static NSString *FirstLiteral(NSString *source,NSString *pattern) {
    NSTextCheckingResult *m=Matches(source,pattern).firstObject;
    return m?Literal(Capture(source,m,1)):nil;
}
static BOOL ApplyLiteralChanges(IPMLXDPreviewSurface *surface,NSString *body) {
    // Do not pretend to know which branch or callback would run.
    if(Matches(body,@"\\b(if|else|switch|for|while|return|goto)\\b|\\^\\s*\\(").count)return NO;
    BOOL changed=NO;
    for(NSTextCheckingResult *m in Matches(body,@"\\b((?:self\\.)?\\w+)\\.text\\s*=\\s*@\"((?:\\\\.|[^\"\\\\])*)\"\\s*;")){
        UIView *v=surface.controls[Capture(body,m,1)];
        NSString *value=Literal(Capture(body,m,2));
        if([v isKindOfClass:UILabel.class]){((UILabel *)v).text=value;changed=YES;}
        else if([v isKindOfClass:UITextField.class]){((UITextField *)v).text=value;changed=YES;}
    }
    for(NSTextCheckingResult *m in Matches(body,@"\\b((?:self\\.)?\\w+)\\.(hidden|enabled|on)\\s*=\\s*(YES|NO)\\s*;")){
        UIView *v=surface.controls[Capture(body,m,1)];NSString *key=Capture(body,m,2);
        BOOL value=[Capture(body,m,3) isEqual:@"YES"];
        if(v && [key isEqual:@"hidden"]){v.hidden=value;changed=YES;}
        else if([v isKindOfClass:UIControl.class] && [key isEqual:@"enabled"]){((UIControl *)v).enabled=value;changed=YES;}
        else if([v isKindOfClass:UISwitch.class] && [key isEqual:@"on"]){((UISwitch *)v).on=value;changed=YES;}
    }
    return changed;
}
UIView *CreateSourcePreview(NSString *,BOOL,BOOL);
static BOOL PreviewNavigation(IPMLXDPreviewSurface *surface,NSString *body) {
    // Recognize a directly constructed, locally defined view controller.
    NSTextCheckingResult *nav=Matches(body,@"\\b(pushViewController|presentViewController):\\s*(\\w+)\\s+animated:").firstObject;
    if(!nav)return NO;
    NSString *var=Capture(body,nav,2);
    NSString *construct=[NSString stringWithFormat:@"\\b(\\w+)\\s*\\*\\s*%@\\s*=\\s*\\[\\s*\\[?\\s*\\1\\s+(?:alloc|new)\\b",var];
    NSTextCheckingResult *decl=Matches(body,construct).firstObject;
    if(!decl)return NO;
    NSString *cls=Capture(body,decl,1);
    NSString *impl=[NSString stringWithFormat:@"@implementation\\s+%@\\b[\\s\\S]*?@end\\b",cls];
    NSTextCheckingResult *definition=Matches(surface.originalSource,impl).firstObject;
    if(!definition)return NO;
    NSUInteger depth=0;
    for(UIView *p=surface;p;p=p.superview)if([p isKindOfClass:IPMLXDPreviewSurface.class])depth++;
    if(depth>=4)return NO;
    NSString *code=[surface.originalSource substringWithRange:definition.range];
    UIView *child=CreateSourcePreview(code,surface.overrideUserInterfaceStyle==UIUserInterfaceStyleDark,surface.russian);
    if([child isKindOfClass:IPMLXDPreviewSurface.class])((IPMLXDPreviewSurface *)child).originalSource=surface.originalSource;
    UIView *overlay=[UIView new];overlay.backgroundColor=UIColor.systemBackgroundColor;overlay.translatesAutoresizingMaskIntoConstraints=NO;
    [surface addSubview:overlay];
    UIButton *back=[UIButton buttonWithType:UIButtonTypeSystem];[back setTitle:surface.russian?@"‹ Назад":@"‹ Back" forState:UIControlStateNormal];
    back.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeading;back.translatesAutoresizingMaskIntoConstraints=NO;
    __weak UIView *weakOverlay=overlay;
    [back addAction:[UIAction actionWithHandler:^(__kindof UIAction *a){[weakOverlay endEditing:YES];[weakOverlay removeFromSuperview];}] forControlEvents:UIControlEventTouchUpInside];
    child.translatesAutoresizingMaskIntoConstraints=NO;[overlay addSubview:back];[overlay addSubview:child];
    [NSLayoutConstraint activateConstraints:@[
        [overlay.topAnchor constraintEqualToAnchor:surface.topAnchor],[overlay.bottomAnchor constraintEqualToAnchor:surface.bottomAnchor],
        [overlay.leadingAnchor constraintEqualToAnchor:surface.leadingAnchor],[overlay.trailingAnchor constraintEqualToAnchor:surface.trailingAnchor],
        [back.leadingAnchor constraintEqualToAnchor:overlay.leadingAnchor constant:16],[back.topAnchor constraintEqualToAnchor:overlay.topAnchor constant:8],
        [back.heightAnchor constraintEqualToConstant:44],[child.topAnchor constraintEqualToAnchor:back.bottomAnchor],
        [child.leadingAnchor constraintEqualToAnchor:overlay.leadingAnchor],[child.trailingAnchor constraintEqualToAnchor:overlay.trailingAnchor],
        [child.bottomAnchor constraintEqualToAnchor:overlay.bottomAnchor]
    ]];
    return YES;
}
static void SimulateAction(IPMLXDPreviewSurface *surface,NSString *selector,NSString *buttonTitle) {
    if(!surface)return;
    NSString *body=MethodForSelector(surface.originalSource,selector);
    // One level of a simple forwarding call, e.g. [self showDialog].
    NSString *forward=FirstLiteral(body ?: @"",@"\\[\\s*self\\s+(\\w+)\\s*\\]\\s*;");
    if(forward.length && ![forward isEqual:selector]){
        NSString *next=MethodForSelector(surface.originalSource,forward);
        if(next.length)body=[NSString stringWithFormat:@"%@\n%@",body,next];
    }
    if(PreviewNavigation(surface,body ?: @""))return;
    BOOL changed=ApplyLiteralChanges(surface,body ?: @"");
    // Simulate a document picker, never open real user files in a preview.
    NSTextCheckingResult *picker=Matches(body ?: @"",@"\\[\\s*self\\s+pickFile\\s*:\\s*@\"([A-Za-z0-9]+)\"\\s*\\]").firstObject;
    NSString *extension=picker?Capture(body,picker,1):nil;
    NSString *pickerBody=picker?MethodForSelector(surface.originalSource,@"pickFile:"):body;
    if([pickerBody containsString:@"UIDocumentPickerViewController"]){
        UIViewController *vc=PreviewPresenter(surface);
        if(!vc)return;
        NSString *name=extension.length?[NSString stringWithFormat:@"Demo.%@",extension]:@"Demo.file";
        UIAlertController *alert=[UIAlertController alertControllerWithTitle:buttonTitle message:surface.russian?@"Предпросмотр: выбор тестового файла. Настоящие файлы не открываются.":@"Preview: mock file selection. No real files are accessed." preferredStyle:UIAlertControllerStyleAlert];
        __weak IPMLXDPreviewSurface *weak=surface;
        [alert addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){
            IPMLXDPreviewSurface *p=weak;if(!p)return;
            NSString *status=p.russian?[NSString stringWithFormat:@"Тестовый файл: %@",name]:[NSString stringWithFormat:@"Mock file: %@",name];
            UIView *label=p.controls[@"self.status"] ?: p.controls[@"status"];
            if([label isKindOfClass:UILabel.class])((UILabel *)label).text=status;
            Feedback(p,status);
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:surface.russian?@"Отмена":@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [vc presentViewController:alert animated:YES completion:nil];return;
    }
    NSString *alertTitle=FirstLiteral(body ?: @"",@"alertControllerWithTitle:\\s*@\"((?:\\\\.|[^\"\\\\])*)\"");
    if(alertTitle || [body containsString:@"UIAlertController"]){
        UIViewController *vc=PreviewPresenter(surface);if(!vc)return;
        NSString *message=FirstLiteral(body,@"\\bmessage:\\s*@\"((?:\\\\.|[^\"\\\\])*)\"");
        UIAlertController *alert=[UIAlertController alertControllerWithTitle:alertTitle ?: buttonTitle message:message preferredStyle:UIAlertControllerStyleAlert];
        if([body containsString:@"addTextFieldWithConfigurationHandler:"]){
            NSString *placeholder=FirstLiteral(body,@"\\.placeholder\\s*=\\s*@\"((?:\\\\.|[^\"\\\\])*)\"");
            BOOL secure=[body containsString:@"secureTextEntry"];
            [alert addTextFieldWithConfigurationHandler:^(UITextField *f){f.placeholder=secure?(surface.russian?@"Тестовое значение":@"Mock value"):placeholder;f.secureTextEntry=secure;f.autocorrectionType=UITextAutocorrectionTypeNo;}];
        }
        NSUInteger n=0;BOOL addedCancel=NO;
        for(NSTextCheckingResult *m in Matches(body,@"actionWithTitle:\\s*@\"((?:\\\\.|[^\"\\\\])*)\"\\s*style:\\s*UIAlertActionStyle(Default|Cancel|Destructive)")){
            if(n++>=8)break;
            NSString *style=Capture(body,m,2);
            if([style isEqual:@"Cancel"]){if(addedCancel)continue;addedCancel=YES;}
            [alert addAction:[UIAlertAction actionWithTitle:Literal(Capture(body,m,1)) style:[style isEqual:@"Cancel"]?UIAlertActionStyleCancel:[style isEqual:@"Destructive"]?UIAlertActionStyleDestructive:UIAlertActionStyleDefault handler:nil]];
        }
        if(!alert.actions.count)[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        Feedback(surface,surface.russian?@"Диалог: обработчики не выполняются.":@"Dialog preview: handlers are not executed.");
        [vc presentViewController:alert animated:YES completion:nil];return;
    }
    Feedback(surface,changed?(surface.russian?@"Предпросмотр: состояние обновлено.":@"Preview: state updated."):(surface.russian?@"Нажатие распознано. Логика этого действия требует запуска приложения.":@"Tap recognized. This action requires running the app."));
}

UIView *CreateSourcePreview(NSString *source,BOOL dark,BOOL russian) {
    if(source.length>160000)source=[source substringToIndex:160000];
    NSString *original=WithoutComments(source ?: @"");
    source=LayoutSource(original);
    IPMLXDPreviewSurface *screen=[IPMLXDPreviewSurface new];screen.originalSource=original;screen.controls=[NSMutableDictionary dictionary];screen.russian=russian;screen.overrideUserInterfaceStyle=dark?UIUserInterfaceStyleDark:UIUserInterfaceStyleLight;
    screen.backgroundColor=UIColor.systemBackgroundColor;screen.layer.cornerRadius=20;screen.clipsToBounds=YES;
    UIScrollView *scroll=[UIScrollView new];scroll.translatesAutoresizingMaskIntoConstraints=NO;[screen addSubview:scroll];
    UIStackView *stack=[UIStackView new];stack.axis=UILayoutConstraintAxisVertical;stack.spacing=12;stack.translatesAutoresizingMaskIntoConstraints=NO;
    NSTextCheckingResult *stackDecl=Matches(source,@"\\b(?:UIStackView\\s*\\*\\s*(\\w+)|((?:self\\.)?\\w+))\\s*=\\s*\\[\\s*\\[?\\s*UIStackView\\b").firstObject;
    NSString *stackName=stackDecl?Capture(source,stackDecl,1):nil;if(stackDecl && !stackName.length)stackName=Capture(source,stackDecl,2);
    NSString *stackEscaped=[NSRegularExpression escapedPatternForString:stackName ?: @""];
    CGFloat (^inset)(NSString *,CGFloat,BOOL)=^CGFloat(NSString *edge,CGFloat fallback,BOOL reverse){
        if(!stackName.length)return fallback;
        NSString *p=[NSString stringWithFormat:@"\\[\\s*%@\\.%@Anchor\\s+constraintEqualToAnchor:[^\\]]*?\\bconstant:\\s*(-?[0-9]+(?:\\.[0-9]+)?)",stackEscaped,edge];
        NSString *n=FirstLiteral(source,p);return n?MAX(0,MIN(80,n.doubleValue*(reverse?-1:1))):fallback;
    };
    CGFloat leading=inset(@"leading",16,NO),trailing=inset(@"trailing",16,YES),top=inset(@"top",18,NO),bottom=inset(@"bottom",18,YES);
    if(stackName.length && Matches(source,[NSString stringWithFormat:@"\\b%@\\.axis\\s*=\\s*UILayoutConstraintAxisHorizontal",stackEscaped]).count)stack.axis=UILayoutConstraintAxisHorizontal;
    [scroll addSubview:stack];[NSLayoutConstraint activateConstraints:@[
      [scroll.leadingAnchor constraintEqualToAnchor:screen.leadingAnchor],[scroll.trailingAnchor constraintEqualToAnchor:screen.trailingAnchor],
      [scroll.topAnchor constraintEqualToAnchor:screen.topAnchor],[scroll.bottomAnchor constraintEqualToAnchor:screen.bottomAnchor],
      [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:leading],
      [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-trailing],
      [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:top],
      [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-bottom],
      [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-(leading+trailing)]
    ]];
    NSTextCheckingResult *spacing=Matches(source,@"\\b(?:self\\.)?\\w+\\.spacing\\s*=\\s*([0-9.]+)").firstObject;
    if(spacing)stack.spacing=MAX(0,MIN(48,[Capture(source,spacing,1) doubleValue]));
    NSString *title=nil;
    for(NSTextCheckingResult *m in Matches(source,@"\\bself\\.title\\s*=\\s*@\"((?:\\\\.|[^\"\\\\])*)\"")) {title=Literal(Capture(source,m,1));break;}

    for(NSTextCheckingResult *m in Matches(source,@"\\b(?:self\\.view|vc\\.view)\\.backgroundColor\\s*=\\s*UIColor\\.([A-Za-z]+)")) {
        UIColor *color=Color(Capture(source,m,1));if(color)screen.backgroundColor=color;break;
    }
    NSUInteger count=0;
    NSMutableArray<NSDictionary *> *ordered=[NSMutableArray array];
    NSString *types=@"UILabel|UIButton|UITextField|UISearchBar|UISwitch|UIImageView|UITableView|UISlider|UISegmentedControl|UIStepper|UITextView|UIActivityIndicatorView|UIProgressView";
    NSString *declaration=[NSString stringWithFormat:@"\\b(%@)\\s*\\*\\s*(\\w+)\\s*=|\\b(self\\.\\w+)\\s*=\\s*\\[\\s*\\[?\\s*(%@)\\b",types,types];
    NSArray<NSTextCheckingResult *> *declarations=Matches(source,declaration);
    for(NSUInteger index=0;index<declarations.count;index++){
        NSTextCheckingResult *m=declarations[index];
        if(count>=40)break;
        NSString *type=Capture(source,m,1),*var=Capture(source,m,2);
        if(!type.length){type=Capture(source,m,4);var=Capture(source,m,3);}
        NSString *escaped=[NSRegularExpression escapedPatternForString:var];
        NSUInteger begin=NSMaxRange(m.range),end=source.length;
        for(NSUInteger next=index+1;next<declarations.count;next++){
            NSTextCheckingResult *other=declarations[next];
            NSString *otherVar=Capture(source,other,2);if(!otherVar.length)otherVar=Capture(source,other,3);
            if([otherVar isEqualToString:var]){end=other.range.location;break;}
        }
        NSString *tail=[source substringWithRange:NSMakeRange(begin,end-begin)];
        // Bound each declaration's properties to the source after its declaration.
        NSString *prefix=[NSString stringWithFormat:@"\\b%@\\.",escaped];
        NSString *(^property)(NSString *)=^NSString *(NSString *key){
            NSString *pattern=[NSString stringWithFormat:@"%@%@\\s*=\\s*@\"((?:\\\\.|[^\"\\\\])*)\"",prefix,key];
            NSTextCheckingResult *hit=Matches(tail,pattern).firstObject;return hit?Literal(Capture(tail,hit,1)):nil;
        };
        UIColor *(^colorProperty)(NSString *)=^UIColor *(NSString *key){
            NSTextCheckingResult *hit=Matches(tail,[NSString stringWithFormat:@"%@%@\\s*=\\s*UIColor\\.([A-Za-z]+)",prefix,key]).firstObject;
            return hit?Color(Capture(tail,hit,1)):nil;
        };
        UIView *element=nil;
        if([type isEqual:@"UILabel"]) {
            NSString *value=property(@"text");if(!value)continue;
            UILabel *label=Label(value,17,UIFontWeightRegular);
            NSTextCheckingResult *font=Matches(tail,[NSString stringWithFormat:@"%@font\\s*=\\s*\\[UIFont\\s+(boldSystemFontOfSize|systemFontOfSize):\\s*([0-9.]+)",prefix]).firstObject;
            if(font) label.font=[UIFont systemFontOfSize:MAX(9,MIN(48,[Capture(tail,font,2) doubleValue])) weight:[Capture(tail,font,1) hasPrefix:@"bold"]?UIFontWeightBold:UIFontWeightRegular];
            label.textColor=colorProperty(@"textColor")?:UIColor.labelColor;
            NSTextCheckingResult *align=Matches(tail,[NSString stringWithFormat:@"%@textAlignment\\s*=\\s*NSTextAlignment(Center|Right|Left|Natural|Justified)",prefix]).firstObject;
            if(align){NSString *a=Capture(tail,align,1);label.textAlignment=[a isEqual:@"Center"]?NSTextAlignmentCenter:[a isEqual:@"Right"]?NSTextAlignmentRight:[a isEqual:@"Justified"]?NSTextAlignmentJustified:[a isEqual:@"Left"]?NSTextAlignmentLeft:NSTextAlignmentNatural;}
            element=label;
        }else if([type isEqual:@"UIButton"]){
            NSTextCheckingResult *hit=Matches(tail,[NSString stringWithFormat:@"\\[%@\\s+setTitle:\\s*@\"((?:\\\\.|[^\"\\\\])*)\"",escaped]).firstObject;
            if(!hit)continue;
            UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];[button setTitle:Literal(Capture(tail,hit,1)) forState:UIControlStateNormal];
            button.titleLabel.font=[UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];button.backgroundColor=colorProperty(@"backgroundColor")?:UIColor.systemBlueColor;
            NSTextCheckingResult *font=Matches(tail,[NSString stringWithFormat:@"%@titleLabel\\.font\\s*=\\s*\\[UIFont\\s+(boldSystemFontOfSize|systemFontOfSize):\\s*([0-9.]+)",prefix]).firstObject;
            if(font)button.titleLabel.font=[UIFont systemFontOfSize:MAX(9,MIN(48,[Capture(tail,font,2) doubleValue])) weight:[Capture(tail,font,1) hasPrefix:@"bold"]?UIFontWeightBold:UIFontWeightRegular];
            NSTextCheckingResult *fg=Matches(tail,[NSString stringWithFormat:@"\\[%@\\s+setTitleColor:\\s*UIColor\\.([A-Za-z]+)",escaped]).firstObject;
            [button setTitleColor:fg?(Color(Capture(tail,fg,1))?:UIColor.whiteColor):UIColor.whiteColor forState:UIControlStateNormal];
            NSTextCheckingResult *height=Matches(tail,[NSString stringWithFormat:@"\\[%@\\.heightAnchor\\s+constraintEqualToConstant:\\s*([0-9.]+)",escaped]).firstObject;
            CGFloat h=height?MAX(24,MIN(200,[Capture(tail,height,1) doubleValue])):45;
            button.layer.cornerRadius=12;[button.heightAnchor constraintEqualToConstant:h].active=YES;element=button;
            NSString *selector=FirstLiteral(tail,[NSString stringWithFormat:@"\\[\\s*%@\\s+addTarget:[^;]*?action:\\s*@selector\\s*\\(\\s*(\\w+:?)\\s*\\)",escaped]);
            NSString *caption=button.currentTitle ?: @"";
            __weak IPMLXDPreviewSurface *weak=screen;
            [button addAction:[UIAction actionWithHandler:^(__kindof UIAction *a){SimulateAction(weak,selector,caption);}] forControlEvents:UIControlEventTouchUpInside];
        }else if([type isEqual:@"UITextField"]){
            UITextField *field=[UITextField new];field.placeholder=property(@"placeholder");field.text=property(@"text");field.borderStyle=UITextBorderStyleRoundedRect;
            field.secureTextEntry=Matches(tail,[NSString stringWithFormat:@"%@secureTextEntry\\s*=\\s*YES",prefix]).count>0;
            field.autocorrectionType=UITextAutocorrectionTypeNo;[field.heightAnchor constraintEqualToConstant:40].active=YES;element=field;
        }else if([type isEqual:@"UISearchBar"]){
            UISearchBar *bar=[UISearchBar new];bar.placeholder=property(@"placeholder")?:@"Search";bar.autocorrectionType=UITextAutocorrectionTypeNo;
            [bar.heightAnchor constraintEqualToConstant:48].active=YES;element=bar;
        }else if([type isEqual:@"UISwitch"]){
            UISwitch *toggle=[UISwitch new];toggle.on=Matches(tail,[NSString stringWithFormat:@"%@on\\s*=\\s*YES",prefix]).count>0;element=toggle;
        }else if([type isEqual:@"UISlider"] || [type isEqual:@"UIStepper"]){
            double (^number)(NSString *,double)=^double(NSString *key,double fallback){
                NSString *value=FirstLiteral(tail,[NSString stringWithFormat:@"%@%@\\s*=\\s*(-?[0-9]+(?:\\.[0-9]+)?)",prefix,key]);
                return value?MAX(-100000,MIN(100000,value.doubleValue)):fallback;
            };
            double lo=number(@"minimumValue",0),hi=MAX(lo+0.001,number(@"maximumValue",[type isEqual:@"UISlider"]?1:100)),value=MAX(lo,MIN(hi,number(@"value",lo)));
            if([type isEqual:@"UISlider"]){UISlider *slider=[UISlider new];slider.minimumValue=lo;slider.maximumValue=hi;slider.value=value;element=slider;}
            else {UIStepper *stepper=[UIStepper new];stepper.minimumValue=lo;stepper.maximumValue=hi;stepper.value=value;stepper.stepValue=MAX(0.001,number(@"stepValue",1));element=stepper;}
        }else if([type isEqual:@"UISegmentedControl"]){
            NSString *items=FirstLiteral(tail,@"initWithItems:\\s*@\\[([^\\]]*)\\]");
            NSMutableArray *titles=[NSMutableArray array];
            for(NSTextCheckingResult *m in Matches(items ?: @"",@"@\"((?:\\\\.|[^\"\\\\])*)\"")){
                if(titles.count>=12)break;[titles addObject:Literal(Capture(items,m,1))];
            }
            if(!titles.count)continue;
            UISegmentedControl *control=[[UISegmentedControl alloc] initWithItems:titles];
            NSString *selected=FirstLiteral(tail,[NSString stringWithFormat:@"%@selectedSegmentIndex\\s*=\\s*(-?[0-9]+)",prefix]);
            control.selectedSegmentIndex=selected?MAX(-1,MIN((NSInteger)titles.count-1,selected.integerValue)):0;element=control;
        }else if([type isEqual:@"UITextView"]){
            UITextView *view=[UITextView new];view.text=property(@"text");view.font=[UIFont systemFontOfSize:16];view.layer.cornerRadius=8;
            view.backgroundColor=UIColor.secondarySystemBackgroundColor;[view.heightAnchor constraintEqualToConstant:100].active=YES;element=view;
        }else if([type isEqual:@"UIProgressView"]){
            UIProgressView *progress=[UIProgressView new];NSString *value=FirstLiteral(tail,[NSString stringWithFormat:@"%@progress\\s*=\\s*([0-9.]+)",prefix]);progress.progress=MAX(0,MIN(1,value.doubleValue));element=progress;
        }else if([type isEqual:@"UIActivityIndicatorView"]){
            UIActivityIndicatorView *indicator=[[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
            if(Matches(tail,[NSString stringWithFormat:@"\\[\\s*%@\\s+startAnimating\\s*\\]",escaped]).count)[indicator startAnimating];element=indicator;
        }else if([type isEqual:@"UIImageView"]){
            NSTextCheckingResult *hit=Matches(tail,[NSString stringWithFormat:@"%@image\\s*=\\s*\\[UIImage\\s+systemImageNamed:@\"([A-Za-z0-9.]+)\"",prefix]).firstObject;
            if(!hit)continue;UIImageView *image=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:Capture(tail,hit,1)]];image.contentMode=UIViewContentModeScaleAspectFit;
            [image.heightAnchor constraintEqualToConstant:44].active=YES;element=image;
        }else if([type isEqual:@"UITableView"]){
            UILabel *placeholder=Label(russian?@"Таблица · данные во время запуска":@"Table · runtime data",15,UIFontWeightMedium);
            placeholder.textColor=UIColor.secondaryLabelColor;placeholder.backgroundColor=UIColor.secondarySystemBackgroundColor;[placeholder.heightAnchor constraintEqualToConstant:52].active=YES;element=placeholder;
        }
        if(element){
            UIColor *background=colorProperty(@"backgroundColor");if(background)element.backgroundColor=background;
            NSTextCheckingResult *corner=Matches(tail,[NSString stringWithFormat:@"%@layer\\.cornerRadius\\s*=\\s*([0-9.]+)",prefix]).firstObject;
            if(corner){element.layer.cornerRadius=MAX(0,MIN(40,[Capture(tail,corner,1) doubleValue]));element.clipsToBounds=YES;}
            element.hidden=Matches(tail,[NSString stringWithFormat:@"%@hidden\\s*=\\s*YES",prefix]).count>0;
            if([element isKindOfClass:UIControl.class] && Matches(tail,[NSString stringWithFormat:@"%@enabled\\s*=\\s*NO",prefix]).count)((UIControl *)element).enabled=NO;
            screen.controls[var]=element;
            if([element isKindOfClass:UIControl.class] && ![element isKindOfClass:UIButton.class]){
                NSString *selector=FirstLiteral(tail,[NSString stringWithFormat:@"\\[\\s*%@\\s+addTarget:[^;]*?action:\\s*@selector\\s*\\(\\s*(\\w+:?)\\s*\\)",escaped]);
                if(selector.length){__weak IPMLXDPreviewSurface *weak=screen;
                    UIControlEvents event=[element isKindOfClass:UITextField.class]?UIControlEventEditingChanged:UIControlEventValueChanged;
                    [(UIControl *)element addAction:[UIAction actionWithHandler:^(__kindof UIAction *a){SimulateAction(weak,selector,@"");}] forControlEvents:event];}
            }
            NSString *addition=[NSString stringWithFormat:@"\\b(?:addArrangedSubview|addSubview):\\s*%@\\s*\\]",escaped];
            NSTextCheckingResult *placed=Matches(tail,addition).firstObject;
            NSUInteger position=placed?begin+placed.range.location:m.range.location;
            [ordered addObject:@{@"view":element,@"position":@(position)}];count++;
        }
    }
    [ordered sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [a[@"position"] compare:b[@"position"]];}];
    for(NSDictionary *entry in ordered)[stack addArrangedSubview:entry[@"view"]];
    if(title.length){
        BOOL duplicate=NO;
        for(UIView *v in stack.arrangedSubviews)if([v isKindOfClass:UILabel.class] && [((UILabel *)v).text isEqualToString:title]){duplicate=YES;break;}
        if(!duplicate){UILabel *nav=Label(title,17,UIFontWeightSemibold);nav.textAlignment=NSTextAlignmentCenter;[stack insertArrangedSubview:nav atIndex:0];}
    }
    if(!count && !title.length) [stack addArrangedSubview:Label(russian?@"Поддерживаемые элементы не найдены в этом файле.":@"No supported elements found in this file.",16,UIFontWeightMedium)];
    screen.feedback=Label(@"",12,UIFontWeightRegular);screen.feedback.textColor=UIColor.secondaryLabelColor;
    screen.feedback.hidden=YES;[stack addArrangedSubview:screen.feedback];
    scroll.keyboardDismissMode=UIScrollViewKeyboardDismissModeInteractive;
    return screen;
}

static NSString *SwiftPreviewText(NSString *literal,NSDictionary *state) {
    NSMutableString *out=[literal mutableCopy];
    for(NSTextCheckingResult *hit in [Matches(literal,@"\\\\\\(([A-Za-z_][A-Za-z0-9_]*)\\)") reverseObjectEnumerator]){
        NSString *name=Capture(literal,hit,1);id value=state[name];
        if(value)[out replaceCharactersInRange:hit.range withString:[value isKindOfClass:NSString.class]?value:[value description]];
    }
    return Literal(out);
}
UIView *CreateSwiftSourcePreview(NSString *source,BOOL dark,BOOL russian) {
    UIView *surface=[UIView new];surface.backgroundColor=dark?UIColor.blackColor:UIColor.systemBackgroundColor;
    surface.overrideUserInterfaceStyle=dark?UIUserInterfaceStyleDark:UIUserInterfaceStyleLight;
    UIScrollView *scroll=[UIScrollView new];scroll.translatesAutoresizingMaskIntoConstraints=NO;[surface addSubview:scroll];
    UIStackView *stack=[UIStackView new];stack.axis=UILayoutConstraintAxisVertical;stack.spacing=12;stack.alignment=UIStackViewAlignmentFill;stack.translatesAutoresizingMaskIntoConstraints=NO;[scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[[scroll.topAnchor constraintEqualToAnchor:surface.safeAreaLayoutGuide.topAnchor],[scroll.bottomAnchor constraintEqualToAnchor:surface.bottomAnchor],[scroll.leadingAnchor constraintEqualToAnchor:surface.leadingAnchor],[scroll.trailingAnchor constraintEqualToAnchor:surface.trailingAnchor],[stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:24],[stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24],[stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:20],[stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-20],[stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40]]];
    UILabel *notice=Label(russian?@"SwiftUI · симуляция интерфейса":@"SwiftUI · simulated interface",13,UIFontWeightMedium);notice.textColor=UIColor.secondaryLabelColor;[stack addArrangedSubview:notice];
    if(source.length>200000 || [source containsString:@"\"\"\""] || [source containsString:@"#\""] || [source containsString:@"/*"]){[stack addArrangedSubview:Label(russian?@"Сложный исходный код не поддерживается.":@"Complex source is not supported.",16,UIFontWeightRegular)];return surface;}
    NSString *body=WithoutComments(source);
    NSMutableDictionary *state=[NSMutableDictionary dictionary];
    NSMutableArray<NSDictionary *> *labels=[NSMutableArray array];
    for(NSTextCheckingResult *hit in Matches(body,@"(?m)@State\\s+(?:private\\s+)?var\\s+([A-Za-z_][A-Za-z0-9_]*)\\s*(?::\\s*(?:Int|String|Bool))?\\s*=\\s*(\"(?:\\\\.|[^\"\\\\])*\"|true\\b|false\\b|-?[0-9]{1,9}\\b)")){
        if(state.count>=30)break;
        NSString *name=Capture(body,hit,1),*literal=Capture(body,hit,2);
        if([literal hasPrefix:@"\""]){NSString *text=[literal substringWithRange:NSMakeRange(1,literal.length-2)];if(![text containsString:@"\\("])state[name]=Literal(text);}
        else if([literal isEqual:@"true"] || [literal isEqual:@"false"])state[name]=@([literal isEqual:@"true"]);
        else state[name]=@([literal integerValue]);
    }
    void(^refresh)(void)=^{for(NSDictionary *entry in labels){UILabel *label=entry[@"label"];label.text=SwiftPreviewText(entry[@"literal"],state);}};
    NSUInteger count=0;UILabel *feedback=Label(@"",13,UIFontWeightRegular);feedback.textColor=UIColor.secondaryLabelColor;feedback.hidden=YES;
    for(NSTextCheckingResult *hit in Matches(body,@"\\b(Text|Button|TextField|Toggle|Label|Image)\\s*\\(\\s*(?:systemName\\s*:\\s*)?\"((?:\\\\.|[^\"\\\\])*)\"")){
        if(count>=30)break;
        NSString *kind=Capture(body,hit,1),*literal=Capture(body,hit,2);
        NSString *value=SwiftPreviewText(literal,state);UIView *control=nil;
        NSUInteger tailStart=NSMaxRange(hit.range),tailLength=MIN((NSUInteger)300,body.length-tailStart);
        NSString *tail=[body substringWithRange:NSMakeRange(tailStart,tailLength)];
        if([kind isEqual:@"Button"]){
            UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];[button setTitle:value forState:UIControlStateNormal];
            NSTextCheckingResult *action=Matches(tail,@"^\\s*\\)\\s*\\{\\s*([A-Za-z_][A-Za-z0-9_]*)\\s*(?:([+-])=\\s*([0-9]{1,6})|\\.(toggle)\\(\\))\\s*\\}").firstObject;
            NSString *key=action?Capture(tail,action,1):@"",*op=action?Capture(tail,action,2):@"";
            NSInteger delta=action?[Capture(tail,action,3) integerValue]:0;BOOL toggle=action && Capture(tail,action,4).length;
            [button addAction:[UIAction actionWithTitle:@"" image:nil identifier:nil handler:^(__kindof UIAction *a){
                id old=state[key];BOOL changed=NO;
                if([old isKindOfClass:NSNumber.class]){
                    if(toggle){state[key]=@(![old boolValue]);changed=YES;}
                    else if(op.length){long long n=[old longLongValue];if(n>=-1000000000 && n<=1000000000){state[key]=@(n+([op isEqual:@"-"]?-delta:delta));changed=YES;}}
                }
                refresh();feedback.hidden=NO;feedback.text=changed?(russian?@"Состояние предпросмотра обновлено.":@"Preview state updated."):[NSString stringWithFormat:russian?@"Нажато: %@ (код не выполняется)":@"Tapped: %@ (code not executed)",value];
            }] forControlEvents:UIControlEventTouchUpInside];control=button;
        }else if([kind isEqual:@"TextField"]){
            UITextField *field=[UITextField new];field.placeholder=value;field.borderStyle=UITextBorderStyleRoundedRect;
            NSTextCheckingResult *binding=Matches(tail,@"^\\s*,\\s*text\\s*:\\s*\\$([A-Za-z_][A-Za-z0-9_]*)").firstObject;
            NSString *key=binding?Capture(tail,binding,1):@"";
            if([state[key] isKindOfClass:NSString.class]){field.text=state[key];[field addAction:[UIAction actionWithTitle:@"" image:nil identifier:nil handler:^(__kindof UIAction *a){UITextField *sender=(UITextField *)a.sender;state[key]=sender.text ?: @"";refresh();}] forControlEvents:UIControlEventEditingChanged];}
            control=field;
        }else if([kind isEqual:@"Toggle"]){
            UISwitch *toggleView=[UISwitch new];
            NSTextCheckingResult *binding=Matches(tail,@"^\\s*,\\s*isOn\\s*:\\s*\\$([A-Za-z_][A-Za-z0-9_]*)").firstObject;
            NSString *key=binding?Capture(tail,binding,1):@"";
            if([state[key] isKindOfClass:NSNumber.class]){toggleView.on=[state[key] boolValue];[toggleView addAction:[UIAction actionWithTitle:@"" image:nil identifier:nil handler:^(__kindof UIAction *a){UISwitch *sender=(UISwitch *)a.sender;state[key]=@(sender.on);refresh();}] forControlEvents:UIControlEventValueChanged];}
            UIStackView *row=[[UIStackView alloc] initWithArrangedSubviews:@[Label(value,17,UIFontWeightRegular),toggleView]];row.axis=UILayoutConstraintAxisHorizontal;row.spacing=8;control=row;
        }else if([kind isEqual:@"Image"]){
            UIImageView *image=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:value]];image.contentMode=UIViewContentModeScaleAspectFit;[image.heightAnchor constraintEqualToConstant:50].active=YES;control=image;
        }else{UILabel *label=Label(value,17,UIFontWeightRegular);[labels addObject:@{@"label":label,@"literal":literal}];control=label;}
        [stack addArrangedSubview:control];count++;
    }
    if(!count)[stack addArrangedSubview:Label(russian?@"Нет поддерживаемых литеральных SwiftUI-элементов.":@"No supported literal SwiftUI elements.",16,UIFontWeightRegular)];
    [stack addArrangedSubview:feedback];
    return surface;
}
