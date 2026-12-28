#pragma once
#include <math.h>
// Convert UIKit XML to Swift. Only allowlisted UIKit types and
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
@property(nonatomic,strong) NSMutableDictionary *kinds;
@property(nonatomic,strong) NSMutableSet *targets;
@property(nonatomic,copy) NSString *controller,*variation,*mask,*constraintID;
@property(nonatomic,strong) NSMutableDictionary *changes;
@property(nonatomic) NSInteger count;
@end
@implementation IPMStoryboardReader
- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)tag namespaceURI:(NSString *)uri qualifiedName:(NSString *)q attributes:(NSDictionary *)a {
    NSString *owner=self.stack.lastObject ?: @"";
    if([tag isEqual:@"document"])self.initial=a[@"initialViewController"];
    NSDictionary *controllers=@{@"viewController":@"UIViewController",@"navigationController":@"UINavigationController",@"tabBarController":@"UITabBarController",@"tableViewController":@"UITableViewController"};
    if(controllers[tag]){
        self.controller=tag;
        self.kinds=[NSMutableDictionary dictionary];self.changes=[NSMutableDictionary dictionary];
        self.code=[NSMutableString string];
        self.sceneID=a[@"id"];self.identifier=a[@"storyboardIdentifier"];
        self.ids=[NSMutableDictionary dictionary];self.links=[NSMutableArray array];self.count=0;
        NSString *type=a[@"customClass"] ?: controllers[tag];
        if(!self.sceneID || [type rangeOfString:@"\\A[A-Za-z_][A-Za-z0-9_]*\\z" options:NSRegularExpressionSearch].location==NSNotFound){self.problem=@"controller";[parser abortParsing];return;}
        [self.code appendFormat:@"let vc = %@()\n",type];
        owner=@"vc";self.ids[self.sceneID]=owner;
        if(![tag isEqual:@"viewController"] && ![tag isEqual:@"tableViewController"])
            [self.code appendString:@"var children: [UIViewController] = []\n"];
        if(a[@"title"])[self.code appendFormat:@"vc.title = %@\n",IBText(a[@"title"])];
    }else if(self.code){
        NSString *kind=@{@"view":@"UIView",@"label":@"UILabel",@"button":@"UIButton",@"textField":@"UITextField",@"textView":@"UITextView",@"imageView":@"UIImageView",@"slider":@"UISlider",@"switch":@"UISwitch",@"progressView":@"UIProgressView",@"scrollView":@"UIScrollView",@"stackView":@"UIStackView",@"tableView":@"UITableView",@"collectionView":@"UICollectionView",@"segmentedControl":@"UISegmentedControl",@"pageControl":@"UIPageControl",@"stepper":@"UIStepper",@"datePicker":@"UIDatePicker",@"activityIndicatorView":@"UIActivityIndicatorView",@"searchBar":@"UISearchBar",@"pickerView":@"UIPickerView",@"visualEffectView":@"UIVisualEffectView"}[tag];
        if(kind){
            if([owner isEqual:@"vc"] && self.count){self.problem=@"multiple root views";[parser abortParsing];return;}
            NSString *v=[NSString stringWithFormat:@"v%ld",(long)self.count];self.count+=1;
            NSString *type=a[@"customClass"] ?: kind;
            if([type rangeOfString:@"\\A[A-Za-z_][A-Za-z0-9_]*\\z" options:NSRegularExpressionSearch].location==NSNotFound){self.problem=tag;[parser abortParsing];return;}
            NSString *init=[type stringByAppendingString:@"()"];
            if([type isEqual:@"UIButton"])init=@"UIButton(type: .system)";
            if([tag isEqual:@"collectionView"])init=[type stringByAppendingString:@"(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())"];
            if([tag isEqual:@"tableView"]){
                NSString *style=[@[@"grouped",@"insetGrouped"] containsObject:a[@"style"] ?: @""]?a[@"style"]:@"plain";
                init=[NSString stringWithFormat:@"%@(frame: .zero, style: .%@)",type,style];
            }
            [self.code appendFormat:@"let %@ = %@\n",v,init];
            self.kinds[v]=tag;
            if(![owner isEqual:@"vc"]){
                NSString *op=[self.kinds[owner] isEqual:@"stackView"]?@"addArrangedSubview":@"addSubview";
                [self.code appendFormat:@"%@.%@(%@)\n",owner,op,v];
            }
            if([tag isEqual:@"stackView"]){
                NSDictionary *choices=@{@"axis":@[@"vertical",@"horizontal"],@"alignment":@[@"fill",@"center",@"leading",@"trailing",@"top",@"bottom",@"firstBaseline",@"lastBaseline"],@"distribution":@[@"fill",@"fillEqually",@"fillProportionally",@"equalSpacing",@"equalCentering"]};
                for(NSString *key in @[@"axis",@"alignment",@"distribution"])
                    if([choices[key] containsObject:a[key] ?: @""])[self.code appendFormat:@"%@.%@ = .%@\n",v,key,a[key]];
                if(a[@"spacing"])[self.code appendFormat:@"%@.spacing = %.8g\n",v,[a[@"spacing"] doubleValue]];
                if([a[@"layoutMarginsRelativeArrangement"] boolValue])[self.code appendFormat:@"%@.isLayoutMarginsRelativeArrangement = true\n",v];
            }
            for(NSString *axis in @[@"horizontal",@"vertical"]){
                for(NSString *key in @[@"Hugging",@"CompressionResistance"]){
                    NSString *attr=[NSString stringWithFormat:@"%@%@Priority",axis,key];
                    double priority=[a[attr] doubleValue];
                    if(priority>0 && priority<=1000)[self.code appendFormat:@"%@.setContent%@Priority(UILayoutPriority(rawValue: %.8g), for: .%@)\n",v,key,priority,axis];
                }
            }
            if(a[@"tag"])[self.code appendFormat:@"%@.tag = %ld\n",v,(long)[a[@"tag"] integerValue]];
            if([a[@"hidden"] boolValue])[self.code appendFormat:@"%@.isHidden = true\n",v];
            if([a[@"clipsSubviews"] boolValue])[self.code appendFormat:@"%@.clipsToBounds = true\n",v];
            if([tag isEqual:@"switch"] && [a[@"on"] boolValue])[self.code appendFormat:@"%@.isOn = true\n",v];
            if([tag isEqual:@"slider"])for(NSString *k in @[@"minimumValue",@"maximumValue",@"value"])
                if(a[k])[self.code appendFormat:@"%@.%@ = %.8g\n",v,k,[a[k] doubleValue]];
            if(a[@"text"] && [@[@"label",@"textField",@"textView"] containsObject:tag])[self.code appendFormat:@"%@.text = %@\n",v,IBText(a[@"text"])];
            if(a[@"placeholder"] && [tag isEqual:@"textField"])[self.code appendFormat:@"%@.placeholder = %@\n",v,IBText(a[@"placeholder"])];
            if(a[@"image"] && [tag isEqual:@"imageView"])[self.code appendFormat:@"%@.image = UIImage(named: %@)\n",v,IBText(a[@"image"])];
            if([tag isEqual:@"label"]){
                if(a[@"numberOfLines"])[self.code appendFormat:@"%@.numberOfLines = %ld\n",v,(long)[a[@"numberOfLines"] integerValue]];
                if([@[@"center",@"left",@"right",@"justified"] containsObject:a[@"textAlignment"] ?: @""])[self.code appendFormat:@"%@.textAlignment = .%@\n",v,a[@"textAlignment"]];
            }
            if([a[@"translatesAutoresizingMaskIntoConstraints"] isEqual:@"NO"])[self.code appendFormat:@"%@.translatesAutoresizingMaskIntoConstraints = false\n",v];
            owner=v;
        }else if([tag isEqual:@"segment"] && [self.kinds[owner] isEqual:@"segmentedControl"]){
            [self.code appendFormat:@"%@.insertSegment(withTitle: %@, at: %@.numberOfSegments, animated: false)\n",owner,IBText(a[@"title"] ?: @""),owner];
        }else if([tag isEqual:@"tabBarItem"] || [tag isEqual:@"navigationItem"]){
            NSString *item=[tag isEqual:@"tabBarItem"]?@"tabBarItem":@"navigationItem";
            if(a[@"title"])[self.code appendFormat:@"vc.%@.title = %@\n",item,IBText(a[@"title"])];
            if(a[@"image"] && [tag isEqual:@"tabBarItem"])[self.code appendFormat:@"vc.tabBarItem.image = UIImage(%@: %@)\n",[a[@"catalog"] isEqual:@"system"]?@"systemName":@"named",IBText(a[@"image"])];
        }else if([tag isEqual:@"autoresizingMask"] && self.kinds[owner]){
            NSMutableArray *flags=[NSMutableArray array];
            NSDictionary *keys=@{@"flexibleMinX":@".flexibleLeftMargin",@"flexibleMaxX":@".flexibleRightMargin",@"flexibleMinY":@".flexibleTopMargin",@"flexibleMaxY":@".flexibleBottomMargin",@"widthSizable":@".flexibleWidth",@"heightSizable":@".flexibleHeight"};
            for(NSString *key in [keys.allKeys sortedArrayUsingSelector:@selector(compare:)])if([a[key] boolValue])[flags addObject:keys[key]];
            [self.code appendFormat:@"%@.autoresizingMask = [%@]\n",owner,[flags componentsJoinedByString:@", "]];
        }else if([tag isEqual:@"fontDescription"] && [@[@"label",@"textField",@"textView"] containsObject:self.kinds[owner] ?: @""] && [a[@"pointSize"] doubleValue]>0){
            [self.code appendFormat:@"%@.font = UIFont.%@(ofSize: %.8g)\n",owner,[a[@"type"] isEqual:@"boldSystem"]?@"boldSystemFont":@"systemFont",[a[@"pointSize"] doubleValue]];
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
        }else if([tag isEqual:@"viewLayoutGuide"] && a[@"id"] && self.kinds[owner]){
            NSString *guide=@{@"safeArea":@"safeAreaLayoutGuide",@"readableContent":@"readableContentGuide",@"layoutMargins":@"layoutMarginsGuide",@"contentLayoutGuide":@"contentLayoutGuide",@"frameLayoutGuide":@"frameLayoutGuide"}[a[@"key"] ?: @""];
            if(guide && (![guide hasPrefix:@"contentLayout"] && ![guide hasPrefix:@"frameLayout"] || [self.kinds[owner] isEqual:@"scrollView"]))
                self.ids[a[@"id"]]=[NSString stringWithFormat:@"%@.%@",owner,guide];
            else{
                NSString *var=[NSString stringWithFormat:@"guide%lu",(unsigned long)self.ids.count];
                self.ids[a[@"id"]]=var;
                [self.code appendFormat:@"let %@ = UILayoutGuide()\n%@.addLayoutGuide(%@)\n",var,owner,var];
            }
        }else if([tag isEqual:@"viewControllerLayoutGuide"] && a[@"id"]){
            self.ids[a[@"id"]]=@"v0.safeAreaLayoutGuide";
            self.kinds[a[@"id"]]=a[@"type"] ?: @"";
        }else if([tag isEqual:@"segue"]){
            [self.links addObject:@[owner,tag,a]];
        }else if([tag isEqual:@"variation"]){
            NSString *key=a[@"key"] ?: @"default";
            NSMutableArray *terms=[NSMutableArray array];
            if(![key isEqual:@"default"])for(NSString *term in [key componentsSeparatedByString:@"-"]){
                NSArray *pair=[term componentsSeparatedByString:@"="];
                if(pair.count!=2 || ![@[@"widthClass",@"heightClass"] containsObject:pair.firstObject] || ![@[@"compact",@"regular"] containsObject:pair.lastObject]){
                    self.problem=@"size class";[parser abortParsing];return;
                }
                [terms addObject:[NSString stringWithFormat:@"traits.%@SizeClass == .%@",[pair.firstObject isEqual:@"widthClass"]?@"horizontal":@"vertical",pair.lastObject]];
            }
            self.variation=terms.count?[terms componentsJoinedByString:@" && "]:@"true";
            if(self.constraintID && a[@"constant"]){
                if(!self.changes[self.constraintID])self.changes[self.constraintID]=[NSMutableArray array];
                [self.changes[self.constraintID] addObject:@[self.variation,@"constant",a[@"constant"]]];
            }
        }else if([tag isEqual:@"mask"] && self.variation){
            self.mask=a[@"key"];
        }else if(([tag isEqual:@"include"] || [tag isEqual:@"exclude"]) && self.variation){
            NSString *key=a[@"reference"];
            if(!key || ![self.mask isEqual:@"constraints"]){self.problem=@"non-constraint variation";[parser abortParsing];return;}
            if(!self.changes[key])self.changes[key]=[NSMutableArray array];
            [self.changes[key] addObject:@[self.variation,@"active",[tag isEqual:@"include"]?@"true":@"false"]];
        }else if([tag isEqual:@"prototypes"] || [tag isEqual:@"cells"]){
            self.problem=tag;[parser abortParsing];return;
        }else if([tag isEqual:@"constraint"]){
            self.constraintID=a[@"id"];
            [self.links addObject:@[owner,tag,a]];
        }else if([tag isEqual:@"outlet"] || [tag isEqual:@"action"]){
            [self.links addObject:@[owner,tag,a]];

        }
        if(kind && a[@"id"])self.ids[a[@"id"]]=owner;
    }
    [self.stack addObject:owner];
}
- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)tag namespaceURI:(NSString *)uri qualifiedName:(NSString *)q {
    [self.stack removeLastObject];
    if([tag isEqual:@"constraint"])self.constraintID=nil;
    if([tag isEqual:@"variation"])self.variation=nil;
    if([tag isEqual:@"mask"])self.mask=nil;
    if(![tag isEqual:self.controller] || !self.code)return;
    BOOL nav=[tag isEqual:@"navigationController"],tabs=[tag isEqual:@"tabBarController"];
    if(!self.count && !nav && !tabs){self.problem=@"empty view";[parser abortParsing];return;}
    NSMutableArray *constraints=[NSMutableArray array];
    for(NSArray *link in self.links)if([link[1] isEqual:@"constraint"])[constraints addObject:link];
    for(NSArray *link in self.links)if(![link[1] isEqual:@"constraint"])[constraints addObject:link];
    NSUInteger nextConstraint=0,relationships=0;
    NSMutableString *adaptive=[NSMutableString string],*deactivate=[NSMutableString string],*activate=[NSMutableString string];
    for(NSArray *link in constraints){
        NSString *sender=link[0];NSDictionary *a=link[2];
        if([link[1] isEqual:@"segue"]){
            NSString *kind=a[@"kind"],*dest=a[@"destination"];
            if(!dest.length){self.problem=@"missing segue destination";[parser abortParsing];return;}
            [self.targets addObject:dest];
            if([kind isEqual:@"relationship"] && ((nav && [a[@"relationship"] isEqual:@"rootViewController"]) || (tabs && [a[@"relationship"] isEqual:@"viewControllers"]))){
                ++relationships;
                [self.code appendFormat:@"guard let child%lu = make(nil, scene: %@, visited: path) else { return nil }\nchildren.append(child%lu)\n",(unsigned long)relationships,IBText(dest),(unsigned long)relationships];
            }else if([@[@"button",@"switch",@"segmentedControl"] containsObject:self.kinds[sender] ?: @""] && [@[@"show",@"push",@"presentation",@"modal",@"showDetail"] containsObject:kind ?: @""]){
                NSString *verb=([kind isEqual:@"modal"] || [kind isEqual:@"presentation"])?@"vc.present(next, animated: true)":([kind isEqual:@"showDetail"]?@"vc.showDetailViewController(next, sender: action.sender)":@"vc.show(next, sender: action.sender)");
                [self.code appendFormat:@"%@.addAction(UIAction { [weak vc, self] action in\nguard let vc = vc, let next = self.make(nil, scene: %@) else { return }\nlet segue = UIStoryboardSegue(identifier: %@, source: vc, destination: next)\nif let id = segue.identifier, !vc.shouldPerformSegue(withIdentifier: id, sender: action.sender) { return }\nvc.prepare(for: segue, sender: action.sender)\n%@\n}, for: .%@)\n",sender,IBText(dest),a[@"identifier"]?IBText(a[@"identifier"]):@"nil",verb,[self.kinds[sender] isEqual:@"button"]?@"touchUpInside":@"valueChanged"];
            }else{self.problem=[NSString stringWithFormat:@"segue %@",kind];[parser abortParsing];return;}
            continue;
        }
        if([link[1] isEqual:@"constraint"]){
            NSString *first=a[@"firstItem"]?self.ids[a[@"firstItem"]]:sender;
            NSString *second=self.ids[a[@"secondItem"] ?: @""];
            NSString *one=a[@"firstAttribute"] ?: @"",*two=a[@"secondAttribute"] ?: one;
            if([self.kinds[a[@"firstItem"] ?: @""] isEqual:@"top"])one=@"top";
            if([self.kinds[a[@"firstItem"] ?: @""] isEqual:@"bottom"])one=@"bottom";
            if([self.kinds[a[@"secondItem"] ?: @""] isEqual:@"top"])two=@"top";
            if([self.kinds[a[@"secondItem"] ?: @""] isEqual:@"bottom"])two=@"bottom";
            NSString *relation=a[@"relation"] ?: @"equal";
            NSArray *axes=@[@[@"leading",@"trailing",@"leadingMargin",@"trailingMargin",@"centerX",@"centerXWithinMargins"],@[@"left",@"right",@"leftMargin",@"rightMargin",@"centerX",@"centerXWithinMargins"],@[@"top",@"bottom",@"topMargin",@"bottomMargin",@"firstBaseline",@"lastBaseline",@"centerY",@"centerYWithinMargins"],@[@"width",@"height"]];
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
            NSString *c=[NSString stringWithFormat:@"constraint%lu",(unsigned long)nextConstraint++];
            if(a[@"id"])self.ids[a[@"id"]]=c;
            [self.code appendFormat:@"let %@ = NSLayoutConstraint(item: %@, attribute: .%@, relatedBy: .%@, toItem: %@, attribute: .%@, multiplier: %.9g, constant: %.9g)\n%@.priority = UILayoutPriority(rawValue: %.9g)\n",c,first,one,relation,second ?: @"nil",second?two:@"notAnAttribute",factor,constant,c,priority];
            if(a[@"identifier"])[self.code appendFormat:@"%@.identifier = %@\n",c,IBText(a[@"identifier"])];
            BOOL enabled=![a[@"placeholder"] boolValue] && ![a[@"installed"] isEqual:@"NO"];
            NSArray *rules=self.changes[a[@"id"] ?: @""];
            if(rules.count){
                [adaptive appendFormat:@"var use%@ = %@\nvar value%@: CGFloat = %.9g\n",c,enabled?@"true":@"false",c,constant];
                for(int pass=0;pass<2;pass++)for(NSArray *rule in rules){
                    if([rule[0] isEqual:@"true"]!=(pass==0))continue;
                    if([rule[1] isEqual:@"constant"]){
                        double value=[rule[2] doubleValue];
                        if(!isfinite(value)){self.problem=@"variation constant";[parser abortParsing];return;}
                        [adaptive appendFormat:@"if %@ { value%@ = %.9g }\n",rule[0],c,value];
                    }else [adaptive appendFormat:@"if %@ { use%@ = %@ }\n",rule[0],c,rule[2]];
                }
                [deactivate appendFormat:@"if !use%@ { %@.isActive = false }\n",c,c];
                [activate appendFormat:@"%@.constant = value%@\n%@.isActive = use%@\n",c,c,c,c];
                [self.changes removeObjectForKey:a[@"id"]];
            }else if(enabled)[self.code appendFormat:@"%@.isActive = true\n",c];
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
    if(self.changes.count){self.problem=@"unresolved size class";[parser abortParsing];return;}
    if(adaptive.length){
        if(!self.count){self.problem=@"missing adaptive root";[parser abortParsing];return;}
        [self.code appendFormat:@"let update: (UITraitCollection) -> Void = { traits in\n%@%@%@}\nupdate(v0.traitCollection)\nv0.registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) { (view: UIView, _: UITraitCollection) in update(view.traitCollection) }\n",adaptive,deactivate,activate];
    }
    if(nav || tabs){
        if(!relationships || (nav && relationships!=1)){self.problem=@"container relationship";[parser abortParsing];return;}
        [self.code appendString:@"vc.viewControllers = children\n"];
    }else if([tag isEqual:@"tableViewController"])[self.code appendString:@"vc.tableView = v0\n"];
    else [self.code appendString:@"vc.view = v0\n"];
    [self.code appendString:@"return vc\n"];
    [self.scenes addObject:@{@"id":self.sceneID,@"name":self.identifier ?: @"",@"code":self.code}];
    self.code=nil;
}
@end
static NSString *IBConvert(NSURL *file,NSString **failure){
    NSData *bytes=[NSData dataWithContentsOfURL:file];
    NSString *xml=bytes?[[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding]:nil;
    if(!xml || [xml containsString:@"<!DOCTYPE"] || [xml containsString:@"<!ENTITY"]){*failure=@"invalid XML";return nil;}
    IPMStoryboardReader *r=[IPMStoryboardReader new];
    r.targets=[NSMutableSet set];r.stack=[NSMutableArray array];r.scenes=[NSMutableArray array];
    NSXMLParser *parser=[[NSXMLParser alloc] initWithData:bytes];
    parser.shouldResolveExternalEntities=NO;parser.delegate=r;
    if(![parser parse] || !r.scenes.count){*failure=r.problem ?: @"unsupported XML";return nil;}
    NSSet *ids=[NSSet setWithArray:[r.scenes valueForKey:@"id"]];
    if(ids.count!=r.scenes.count || ![r.targets isSubsetOfSet:ids] || (r.initial && ![ids containsObject:r.initial])){*failure=@"missing or duplicate scene";return nil;}
    NSMutableString *body=[NSMutableString string];
    for(NSDictionary *scene in r.scenes){
        NSString *condition=[scene[@"id"] isEqual:r.initial]?@"identifier == nil":@"false";
        if([scene[@"name"] length])condition=[condition stringByAppendingFormat:@" || identifier == %@",IBText(scene[@"name"])];
        [body appendFormat:@"if scene == %@ || (scene == nil && (%@)) {\nvar path = visited\nguard path.insert(%@).inserted else { return nil }\n%@}\n",IBText(scene[@"id"]),condition,IBText(scene[@"id"]),scene[@"code"]];
    }
    return body;
}
