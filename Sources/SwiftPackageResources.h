#pragma once
#import <Foundation/Foundation.h>

// Keep copied subdirectories while rejecting ambiguous paths and executable payloads.
static BOOL PackageAssetPath(NSString *path){
    if(![path isKindOfClass:NSString.class] || path.length>768)return NO;
    NSString *pattern=@"\\A(?:[A-Za-z0-9_][A-Za-z0-9_ .-]{0,95}/)*[A-Za-z0-9_][A-Za-z0-9_ .-]{0,95}[.](png|jpg|jpeg|gif|json|txt|html|css|mp3|wav|ttf|otf|pdf|plist|strings|stringsdict|csv|xml|dat|svg|bin|md|yaml|yml|js|webp|mp4|m4a|mov|xcprivacy)\\z";
    return ![path.lastPathComponent.lowercaseString isEqual:@"info.plist"] &&
        [path rangeOfString:pattern options:NSRegularExpressionSearch|NSCaseInsensitiveSearch].location!=NSNotFound;
}
static BOOL CompiledInterfacePath(NSString *path){
    if(![path isKindOfClass:NSString.class])return NO;
    return [path rangeOfString:@"\\A(?:[a-zA-Z0-9_-]+[.]lproj/)?[A-Za-z0-9_ -]+[.]storyboardc/(?:Info[.]plist|[A-Za-z0-9_ .~-]+[.]nib(?:/(?:runtime|objects|keyedobjects)[.]nib)?)\\z" options:NSRegularExpressionSearch].location!=NSNotFound;
}
static BOOL XcodeAssetPath(NSString *path){
    if(![path isKindOfClass:NSString.class] || path.length>220 || [path.lastPathComponent.lowercaseString hasPrefix:@"appicon"])return NO;
    if(CompiledInterfacePath(path) || [path isEqual:@"Assets.car"])return YES;
    if(path.pathComponents.count>1 && ![path.pathComponents.firstObject.pathExtension isEqual:@"lproj"]){
        // Asset namespaces cannot overlap executable or bundle directories.
        for(NSString *part in [path.pathComponents subarrayWithRange:NSMakeRange(0,path.pathComponents.count-1)]){
            if([part rangeOfString:@"^[A-Za-z0-9_][A-Za-z0-9_ -]{0,95}$" options:NSRegularExpressionSearch].location==NSNotFound ||
               [@[@"frameworks",@"plugins",@"watch",@"appclips",@"_codesignature",@"demo"] containsObject:part.lowercaseString])return NO;
        }
        return [@[@"jpg",@"jpeg",@"png"] containsObject:path.pathExtension.lowercaseString] && XcodeAssetPath(path.lastPathComponent);
    }
    if(path.pathComponents.count>2)return NO;
    return PackageAssetPath(path) || [path rangeOfString:@"\\A[A-Za-z0-9_][A-Za-z0-9_ .-]{0,95}@[23]x[.](png|jpg|jpeg)\\z" options:NSRegularExpressionSearch].location!=NSNotFound;
}
static BOOL XcodeAssetsValid(NSDictionary *settings){
    NSDictionary *files=settings[@"xcodeAssets"];
    if(!files)return YES;
    if(![files isKindOfClass:NSDictionary.class])return NO;
    NSMutableSet *seen=[NSMutableSet set];
    for(NSString *file in files) @autoreleasepool {
        if(!XcodeAssetPath(file) || [seen containsObject:file.lowercaseString])return NO;
        [seen addObject:file.lowercaseString];
        NSString *encoded=files[file];
        if(![encoded isKindOfClass:NSString.class])return NO;
        NSData *body=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
        if(!body)return NO;
    }
    if([settings[@"resources"] isKindOfClass:NSDictionary.class])
        for(id key in settings[@"resources"])if(![key isKindOfClass:NSString.class] || [seen containsObject:[key lowercaseString]])return NO;
    return YES;
}
static BOOL PackageAssetsValid(NSDictionary *settings){
    if(!XcodeAssetsValid(settings))return NO;
    NSDictionary *groups=settings[@"swiftAssets"],*modules=settings[@"swiftPackages"];
    if(!groups)return YES;
    if(![groups isKindOfClass:NSDictionary.class] || ![modules isKindOfClass:NSDictionary.class])return NO;
    NSMutableSet *seen=[NSMutableSet set];
    for(NSString *name in groups){
        if(![name isKindOfClass:NSString.class] || !modules[name] ||
           [name rangeOfString:@"\\A[A-Za-z_][A-Za-z0-9_]{0,59}\\z" options:NSRegularExpressionSearch].location==NSNotFound)return NO;
        NSDictionary *files=groups[name];
        if(![files isKindOfClass:NSDictionary.class] || !files.count)return NO;
        for(NSString *file in files) @autoreleasepool {
            if(!PackageAssetPath(file))return NO;
            NSString *key=[[name stringByAppendingPathComponent:file] lowercaseString];
            if([seen containsObject:key])return NO;
            [seen addObject:key];
            NSString *encoded=files[file];
            if(![encoded isKindOfClass:NSString.class])return NO;
            NSData *data=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
            if(!data)return NO;
        }
    }
    return YES;
}
