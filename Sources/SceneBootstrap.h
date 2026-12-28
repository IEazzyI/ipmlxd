#pragma once
#import <Foundation/Foundation.h>
// Modify the compiler's temporary input only for a standard UIKit scene template.
static NSString *IPMConnectScene(NSString *source, NSString *board){
    if(![board isKindOfClass:NSString.class] || [board rangeOfString:@"\\A[A-Za-z0-9_ -]+\\z" options:NSRegularExpressionSearch].location==NSNotFound)return source;
    if(![source containsString:@"UIWindowSceneDelegate"] || [source containsString:@"rootViewController"] ||
       [source containsString:@"UIWindow("] || [source containsString:@"UIStoryboard("])return source;
    NSString *(^match)(NSString *)=^NSString *(NSString *pattern){
        NSRange range=[source rangeOfString:pattern options:NSRegularExpressionSearch];
        return range.location==NSNotFound?nil:[source substringWithRange:range];
    };
    if(!match(@"(?m)^[ \\t]*(?:public +|final +)*class +SceneDelegate\\s*:") ||
       !match(@"(?m)^[ \\t]*(?:public +|private +)?var +window\\s*:\\s*UIWindow[?!]"))return source;
    NSString *pattern=@"(?m)^[ \\t]*(?:public +)?func\\s+scene\\s*\\(\\s*_\\s+scene\\s*:\\s*UIScene\\s*,\\s*willConnectTo\\s+\\w+\\s*:\\s*UISceneSession\\s*,\\s*options\\s+\\w+\\s*:\\s*UIScene\\.ConnectionOptions\\s*\\)\\s*\\{";
    NSRange opening=[source rangeOfString:pattern options:NSRegularExpressionSearch];
    if(opening.location==NSNotFound)return source;
    NSMutableString *staged=[source mutableCopy];
    [staged insertString:[NSString stringWithFormat:@"\nif self.window == nil, let ipmScene = scene as? UIWindowScene, let ipmRoot = IPMStoryboard(name: \"%@\").instantiateInitialViewController() { let ipmWindow = UIWindow(windowScene: ipmScene); ipmWindow.rootViewController = ipmRoot; self.window = ipmWindow; ipmWindow.makeKeyAndVisible() }\n",board] atIndex:NSMaxRange(opening)];
    return staged;
}
