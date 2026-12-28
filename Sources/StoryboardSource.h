#pragma once
#include <math.h>
// Convert fixed-frame UIKit XML to Swift. Only allowlisted UIKit types and
// numeric coordinates are emitted as code. User text travels as Base64.
static NSString *IBText(NSString *text){
    NSString *data=[[text dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
    return [NSString stringWithFormat:@"String(decoding: Data(base64Encoded: \"%@\")!, as: UTF8.self)",data];
}
@interface IPMStoryboardReader : NSObject<NSXMLParserDelegate>
@property(nonatomic,strong) NSMutableArray *stack;
@property(nonatomic,strong) NSMutableArray *scenes;
@property(nonatomic,strong) NSMutableDictionary *ids;
@property(nonatomic,strong) NSMutableArray *links;
@property(nonatomic,strong) NSMutableString *code;
@property(nonatomic,copy) NSString *initial,*sceneID,*identifier,*problem;
@property(nonatomic) NSInteger count;
@end
@implementation IPMStoryboardReader
- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)tag namespaceURI:(NSString *)uri qualifiedName:(NSString *)q attributes:(NSDictionary *)a {
    NSString *owner=self.stack.lastObject ?: @"";
    if([tag isEqual:@"document"])self.initial=a[@"initialViewController"];
    if([tag isEqual:@"viewController"]){
        self.code=[NSMutableString string];
        self.sceneID=a[@"id"];self.identifier=a[@"storyboardIdentifier"];
        self.ids=[NSMutableDictionary dictionary];self.links=[NSMutableArray array];self.count=0;
        NSString *type=a[@"customClass"] ?: @"UIViewController";
        if(!self.sceneID || [type rangeOfString:@"\\A[A-Za-z_][A-Za-z0-9_]*\\z" options:NSRegularExpressionSearch].location==NSNotFound){self.problem=@"controller";[parser abortParsing];return;}
        [self.code appendFormat:@"let vc = %@()\n",type];
        owner=@"vc";
        if(a[@"title"])[self.code appendFormat:@"vc.title = %@\n",IBText(a[@"title"])];
    }else if(self.code){
        NSString *kind=@{@"view":@"UIView",@"label":@"UILabel",@"button":@"UIButton",@"textField":@"UITextField",@"textView":@"UITextView",@"imageView":@"UIImageView",@"slider":@"UISlider",@"switch":@"UISwitch",@"progressView":@"UIProgressView",@"scrollView":@"UIScrollView"}[tag];
        if(kind){
            if(a[@"customClass"] || ([owner isEqual:@"vc"] && ![tag isEqual:@"view"])){self.problem=tag;[parser abortParsing];return;}
            NSString *v=[NSString stringWithFormat:@"v%ld",(long)self.count];self.count+=1;
            [self.code appendFormat:@"let %@ = %@\n",v,[tag isEqual:@"button"]?@"UIButton(type: .system)":[kind stringByAppendingString:@"()"]];
            if(![owner isEqual:@"vc"])[self.code appendFormat:@"%@.addSubview(%@)\n",owner,v];
            if(a[@"text"] && [@[@"label",@"textField",@"textView"] containsObject:tag])[self.code appendFormat:@"%@.text = %@\n",v,IBText(a[@"text"])];
            if(a[@"placeholder"] && [tag isEqual:@"textField"])[self.code appendFormat:@"%@.placeholder = %@\n",v,IBText(a[@"placeholder"])];
            if(a[@"image"] && [tag isEqual:@"imageView"])[self.code appendFormat:@"%@.image = UIImage(named: %@)\n",v,IBText(a[@"image"])];
            if([tag isEqual:@"label"]){
                if(a[@"numberOfLines"])[self.code appendFormat:@"%@.numberOfLines = %ld\n",v,(long)[a[@"numberOfLines"] integerValue]];
                if([@[@"center",@"left",@"right",@"justified"] containsObject:a[@"textAlignment"] ?: @""])[self.code appendFormat:@"%@.textAlignment = .%@\n",v,a[@"textAlignment"]];
            }
            if([a[@"translatesAutoresizingMaskIntoConstraints"] isEqual:@"NO"])[self.code appendFormat:@"%@.translatesAutoresizingMaskIntoConstraints = false\n",v];
            owner=v;
        }else if([tag isEqual:@"rect"] && [a[@"key"] isEqual:@"frame"] && [owner hasPrefix:@"v"] && ![owner isEqual:@"vc"]){
            [self.code appendFormat:@"%@.frame = CGRect(x: %.8g, y: %.8g, width: %.8g, height: %.8g)\n",owner,[a[@"x"] doubleValue],[a[@"y"] doubleValue],[a[@"width"] doubleValue],[a[@"height"] doubleValue]];
        }else if([tag isEqual:@"state"] && [a[@"key"] isEqual:@"normal"] && a[@"title"]){
            [self.code appendFormat:@"(%@ as? UIButton)?.setTitle(%@, for: .normal)\n",owner,IBText(a[@"title"])];
        }else if([tag isEqual:@"color"] && [a[@"key"] isEqual:@"backgroundColor"] && ![owner isEqual:@"vc"]){
            if(a[@"red"] || a[@"white"]){
                double white=[a[@"white"] doubleValue];
                [self.code appendFormat:@"%@.backgroundColor = UIColor(red: %.8g, green: %.8g, blue: %.8g, alpha: %.8g)\n",owner,a[@"red"]?[a[@"red"] doubleValue]:white,a[@"green"]?[a[@"green"] doubleValue]:white,a[@"blue"]?[a[@"blue"] doubleValue]:white,a[@"alpha"]?[a[@"alpha"] doubleValue]:1.0];
            }else if([@[@"systemBackgroundColor",@"secondarySystemBackgroundColor",@"systemBlueColor",@"systemRedColor"] containsObject:a[@"systemColor"] ?: @""]){
                NSString *color=a[@"systemColor"];
                [self.code appendFormat:@"%@.backgroundColor = .%@\n",owner,[color substringToIndex:color.length-5]];
            }
        }else if([tag isEqual:@"viewLayoutGuide"] && [a[@"key"] isEqual:@"safeArea"] && a[@"id"]){
            self.ids[a[@"id"]]=[owner stringByAppendingString:@".safeAreaLayoutGuide"];
        }else if([tag isEqual:@"constraint"]){
            [self.links addObject:@[owner,tag,a]];
        }else if([tag isEqual:@"outlet"] || [tag isEqual:@"action"]){
            [self.links addObject:@[owner,tag,a]];
        }else if([@[@"segue",@"stackView",@"collectionView",@"tableView"] containsObject:tag]){
            self.problem=tag;[parser abortParsing];return;
        }
        if(kind && a[@"id"])self.ids[a[@"id"]]=owner;
    }
    [self.stack addObject:owner];
}
- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)tag namespaceURI:(NSString *)uri qualifiedName:(NSString *)q {
    [self.stack removeLastObject];
    if(![tag isEqual:@"viewController"] || !self.code)return;
    if(!self.count){self.problem=@"empty view";[parser abortParsing];return;}
    for(NSArray *link in self.links){
        NSString *sender=link[0];NSDictionary *a=link[2];
        if([link[1] isEqual:@"constraint"]){
            NSString *first=a[@"firstItem"]?self.ids[a[@"firstItem"]]:sender;
            NSString *second=self.ids[a[@"secondItem"] ?: @""];
            NSString *one=a[@"firstAttribute"] ?: @"",*two=a[@"secondAttribute"] ?: one;
            NSString *relation=a[@"relation"] ?: @"equal";
            NSArray *axes=@[@[@"leading",@"trailing",@"centerX"],@[@"left",@"right",@"centerX"],@[@"top",@"bottom",@"centerY"],@[@"width",@"height"]];
            BOOL valid=NO;
            for(NSArray *axis in axes)if([axis containsObject:one] && [axis containsObject:two])valid=YES;
            BOOL dimension=[axes.lastObject containsObject:one];
            double factor=1,constant=[a[@"constant"] doubleValue],priority=a[@"priority"]?[a[@"priority"] doubleValue]:1000;
            if(a[@"multiplier"]){
                NSArray *parts=[a[@"multiplier"] componentsSeparatedByString:@":"];
                factor=[parts.firstObject doubleValue];
                if(parts.count==2)factor/=[parts.lastObject doubleValue];
            }
            if(!valid || !first || [first isEqual:@"vc"] || (!second && (!dimension || a[@"secondItem"])) ||
               ![@[@"equal",@"lessThanOrEqual",@"greaterThanOrEqual"] containsObject:relation] ||
               !isfinite(factor) || !isfinite(constant) || factor<=0 || (!dimension && factor!=1) || !(priority>0 && priority<=1000)){
                self.problem=@"constraint";[parser abortParsing];return;
            }
            [self.code appendFormat:@"do { let c = NSLayoutConstraint(item: %@, attribute: .%@, relatedBy: .%@, toItem: %@, attribute: .%@, multiplier: %.9g, constant: %.9g)\nc.priority = UILayoutPriority(rawValue: %.9g)\nc.isActive = true }\n",first,one,relation,second ?: @"nil",second?two:@"notAnAttribute",factor,constant,priority];
            continue;
        }
        NSString *dest=self.ids[a[@"destination"] ?: @""];
        if([link[1] isEqual:@"outlet"] && dest && [sender isEqual:@"vc"] && [a[@"property"] length]){
            NSString *key=a[@"property"];
            [self.code appendFormat:@"if vc.responds(to: NSSelectorFromString(%@)) { vc.setValue(%@, forKey: %@) }\n",IBText([NSString stringWithFormat:@"set%@%@:",[key substringToIndex:1].uppercaseString,[key substringFromIndex:1]]),dest,IBText(key)];
        }else if([link[1] isEqual:@"action"] && [a[@"destination"] isEqual:self.sceneID] && a[@"selector"]){
            NSString *event=a[@"eventType"] ?: @"touchUpInside";
            if(![@[@"touchUpInside",@"valueChanged",@"editingChanged",@"editingDidEndOnExit"] containsObject:event]){self.problem=event;[parser abortParsing];return;}
            [self.code appendFormat:@"(%@ as? UIControl)?.addTarget(vc, action: NSSelectorFromString(%@), for: .%@)\n",sender,IBText(a[@"selector"]),event];
        }else{self.problem=@"connection";[parser abortParsing];return;}
    }
    [self.code appendString:@"vc.view = v0\nreturn vc\n"];
    [self.scenes addObject:@{@"id":self.sceneID,@"name":self.identifier ?: @"",@"code":self.code}];
    self.code=nil;
}
@end
static NSString *IBConvert(NSURL *file,NSString **failure){
    NSData *bytes=[NSData dataWithContentsOfURL:file];
    NSString *xml=bytes?[[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding]:nil;
    if(!xml || [xml containsString:@"<!DOCTYPE"] || [xml containsString:@"<!ENTITY"]){*failure=@"invalid XML";return nil;}
    IPMStoryboardReader *r=[IPMStoryboardReader new];
    r.stack=[NSMutableArray array];r.scenes=[NSMutableArray array];
    NSXMLParser *parser=[[NSXMLParser alloc] initWithData:bytes];
    parser.shouldResolveExternalEntities=NO;parser.delegate=r;
    if(![parser parse] || !r.scenes.count){*failure=r.problem ?: @"unsupported XML";return nil;}
    NSMutableString *body=[NSMutableString string];
    for(NSDictionary *scene in r.scenes){
        NSString *condition=[scene[@"id"] isEqual:r.initial]?@"identifier == nil":@"false";
        if([scene[@"name"] length])condition=[condition stringByAppendingFormat:@" || identifier == %@",IBText(scene[@"name"])];
        [body appendFormat:@"if %@ {\n%@}\n",condition,scene[@"code"]];
    }
    return body;
}
