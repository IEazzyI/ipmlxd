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
UIView *CreateSourcePreview(NSString *source,BOOL dark,BOOL russian) {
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
    if(source.length>160000) source=[source substringToIndex:160000];
    NSString *title=nil;
    for(NSTextCheckingResult *m in Matches(source,@"\\bself\\.title\\s*=\\s*@\"((?:\\\\.|[^\"\\\\])*)\"")) {title=Literal(Capture(source,m,1));break;}
    if(title.length)[stack addArrangedSubview:Label(title,26,UIFontWeightBold)];
    for(NSTextCheckingResult *m in Matches(source,@"\\b(?:self\\.view|vc\\.view)\\.backgroundColor\\s*=\\s*UIColor\\.([A-Za-z]+)")) {
        UIColor *color=Color(Capture(source,m,1));if(color)screen.backgroundColor=color;break;
    }
    NSUInteger count=0;
    for(NSTextCheckingResult *m in Matches(source,@"\\b(UILabel|UIButton|UITextField|UISearchBar|UISwitch|UIImageView|UITableView)\\s*\\*\\s*(\\w+)\\s*=")) {
        if(count>=40)break;
        NSString *type=Capture(source,m,1),*var=Capture(source,m,2);
        NSString *tail=[source substringFromIndex:NSMaxRange(m.range)];
        // Bound each declaration's properties to the source after its declaration.
        NSString *prefix=[NSString stringWithFormat:@"\\b%@\\.",var];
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
            label.textColor=colorProperty(@"textColor")?:UIColor.labelColor;element=label;
        }else if([type isEqual:@"UIButton"]){
            NSTextCheckingResult *hit=Matches(tail,[NSString stringWithFormat:@"\\[%@\\s+setTitle:\\s*@\"((?:\\\\.|[^\"\\\\])*)\"",var]).firstObject;
            if(!hit)continue;
            UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];[button setTitle:Literal(Capture(tail,hit,1)) forState:UIControlStateNormal];
            button.titleLabel.font=[UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];button.backgroundColor=colorProperty(@"backgroundColor")?:UIColor.systemBlueColor;
            [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];button.layer.cornerRadius=12;[button.heightAnchor constraintEqualToConstant:45].active=YES;element=button;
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
    if(!count && !title.length) [stack addArrangedSubview:Label(russian?@"Поддерживаемые элементы не найдены в этом файле.":@"No supported elements found in this file.",16,UIFontWeightMedium)];
    return screen;
}
