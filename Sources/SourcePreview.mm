#import <UIKit/UIKit.h>

// Restricted source preview. It never evaluates Objective-C or Swift, invokes
// user selectors, loads user dylibs, or attempts to simulate arbitrary code.
static NSArray<NSTextCheckingResult *> *Matches(NSString *text, NSString *pattern) {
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
    NSString *callPattern=@"\\[\\s*self\\s+(\\w+)\\s*:\\s*(@\"(?:\\\\.|[^\"\\\\])*\")\\s+(\\w+)\\s*:\\s*@selector\\s*\\([^)]*\\)\\s*\\]";
    NSArray<NSTextCheckingResult *> *calls=Matches(layout,callPattern);
    NSUInteger expanded=0;
    for(NSTextCheckingResult *call in [calls reverseObjectEnumerator]){
        if(expanded>=24)break;
        NSString *first=Capture(layout,call,1),*literal=Capture(layout,call,2),*second=Capture(layout,call,3);
        NSString *sig=[NSString stringWithFormat:@"(?m)^\\s*-\\s*\\(\\s*void\\s*\\)\\s*%@\\s*:\\s*\\(\\s*NSString\\s*\\*\\s*\\)\\s*(\\w+)\\s+%@\\s*:\\s*\\(\\s*SEL\\s*\\)\\s*\\w+\\s*\\{",first,second];
        NSTextCheckingResult *definition=Matches(source,sig).firstObject;
        NSString *body=MethodBody(source,definition);
        if(!body || body.length>12000)continue;
        NSString *param=Capture(source,definition,1);
        NSArray *buttons=Matches(body,@"\\bUIButton\\s*\\*\\s*(\\w+)\\s*=");
        if(buttons.count!=1)continue;
        NSString *var=Capture(body,buttons.firstObject,1);
        NSString *titlePattern=[NSString stringWithFormat:@"(\\[\\s*%@\\s+setTitle:\\s*)%@\\b",var,param];
        NSTextCheckingResult *title=Matches(body,titlePattern).firstObject;
        if(!title)continue;
        NSMutableString *copy=[body mutableCopy];
        [copy replaceCharactersInRange:title.range withString:[Capture(body,title,1) stringByAppendingString:literal]];
        NSString *unique=[NSString stringWithFormat:@"ipmlxdPreviewButton%lu",(unsigned long)expanded++];
        NSString *token=[NSString stringWithFormat:@"\\b%@\\b",var];
        NSString *replaced=[copy stringByReplacingOccurrencesOfString:token withString:unique options:NSRegularExpressionSearch range:NSMakeRange(0,copy.length)];
        [layout replaceCharactersInRange:call.range withString:replaced];
    }
    return layout;
}

UIView *CreateSourcePreview(NSString *source,BOOL dark,BOOL russian) {
    if(source.length>160000)source=[source substringToIndex:160000];
    source=LayoutSource(source ?: @"");
    UIView *screen=[UIView new];screen.overrideUserInterfaceStyle=dark?UIUserInterfaceStyleDark:UIUserInterfaceStyleLight;
    screen.backgroundColor=UIColor.systemBackgroundColor;screen.layer.cornerRadius=20;screen.clipsToBounds=YES;
    UIScrollView *scroll=[UIScrollView new];scroll.translatesAutoresizingMaskIntoConstraints=NO;[screen addSubview:scroll];
    UIStackView *stack=[UIStackView new];stack.axis=UILayoutConstraintAxisVertical;stack.spacing=12;stack.translatesAutoresizingMaskIntoConstraints=NO;
    [scroll addSubview:stack];[NSLayoutConstraint activateConstraints:@[
      [scroll.leadingAnchor constraintEqualToAnchor:screen.leadingAnchor],[scroll.trailingAnchor constraintEqualToAnchor:screen.trailingAnchor],
      [scroll.topAnchor constraintEqualToAnchor:screen.topAnchor],[scroll.bottomAnchor constraintEqualToAnchor:screen.bottomAnchor],
      [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:16],
      [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-16],
      [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:18],
      [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-18],
      [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-32]
    ]];
    NSTextCheckingResult *spacing=Matches(source,@"\\b(?:self\\.)?\\w+\\.spacing\\s*=\\s*([0-9.]+)").firstObject;
    if(spacing)stack.spacing=MAX(0,MIN(48,[Capture(source,spacing,1) doubleValue]));
    NSString *title=nil;
    for(NSTextCheckingResult *m in Matches(source,@"\\bself\\.title\\s*=\\s*@\"((?:\\\\.|[^\"\\\\])*)\"")) {title=Literal(Capture(source,m,1));break;}

    for(NSTextCheckingResult *m in Matches(source,@"\\b(?:self\\.view|vc\\.view)\\.backgroundColor\\s*=\\s*UIColor\\.([A-Za-z]+)")) {
        UIColor *color=Color(Capture(source,m,1));if(color)screen.backgroundColor=color;break;
    }
    NSUInteger count=0;
    NSString *types=@"UILabel|UIButton|UITextField|UISearchBar|UISwitch|UIImageView|UITableView";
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
            NSTextCheckingResult *font=Matches(tail,[NSString stringWithFormat:@"%@font\\s*=\\s*\\[UIFont\\s+(boldSystemFontOfSize|systemFontOfSize):([0-9.]+)",prefix]).firstObject;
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
            button.layer.cornerRadius=12;[button.heightAnchor constraintEqualToConstant:h].active=YES;button.userInteractionEnabled=NO;element=button;
        }else if([type isEqual:@"UITextField"]){
            UITextField *field=[UITextField new];field.placeholder=property(@"placeholder");field.text=property(@"text");field.borderStyle=UITextBorderStyleRoundedRect;
            // The preview is read-only; no keyboard or application callbacks.
            field.userInteractionEnabled=NO;[field.heightAnchor constraintEqualToConstant:40].active=YES;element=field;
        }else if([type isEqual:@"UISearchBar"]){
            UISearchBar *bar=[UISearchBar new];bar.placeholder=property(@"placeholder")?:@"Search";bar.userInteractionEnabled=NO;
            [bar.heightAnchor constraintEqualToConstant:48].active=YES;element=bar;
        }else if([type isEqual:@"UISwitch"]){
            UISwitch *toggle=[UISwitch new];toggle.on=Matches(tail,[NSString stringWithFormat:@"%@on\\s*=\\s*YES",prefix]).count>0;toggle.userInteractionEnabled=NO;element=toggle;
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
            [stack addArrangedSubview:element];count++;
        }
    }
    if(title.length){
        BOOL duplicate=NO;
        for(UIView *v in stack.arrangedSubviews)if([v isKindOfClass:UILabel.class] && [((UILabel *)v).text isEqualToString:title]){duplicate=YES;break;}
        if(!duplicate){UILabel *nav=Label(title,17,UIFontWeightSemibold);nav.textAlignment=NSTextAlignmentCenter;[stack insertArrangedSubview:nav atIndex:0];}
    }
    if(!count && !title.length) [stack addArrangedSubview:Label(russian?@"Поддерживаемые элементы не найдены в этом файле.":@"No supported elements found in this file.",16,UIFontWeightMedium)];
    return screen;
}
