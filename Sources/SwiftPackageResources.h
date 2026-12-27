#pragma once
#import <Foundation/Foundation.h>

// Keep copied subdirectories while rejecting ambiguous paths and executable payloads.
static BOOL PackageAssetPath(NSString *path){
    if(![path isKindOfClass:NSString.class] || path.length>768)return NO;
    NSString *pattern=@"\\A(?:[A-Za-z0-9_][A-Za-z0-9_ .-]{0,95}/)*[A-Za-z0-9_][A-Za-z0-9_ .-]{0,95}[.](png|jpg|jpeg|gif|json|txt|html|css|mp3|wav|ttf|otf|pdf|plist|strings|stringsdict|csv|xml|dat|svg|bin|md|yaml|yml|js|webp|mp4|m4a|mov|xcprivacy)\\z";
    return ![path.lastPathComponent.lowercaseString isEqual:@"info.plist"] &&
        [path rangeOfString:pattern options:NSRegularExpressionSearch|NSCaseInsensitiveSearch].location!=NSNotFound;
}
static BOOL XcodeAssetPath(NSString *path){
    if(![path isKindOfClass:NSString.class] || path.length>220 || [path.lastPathComponent.lowercaseString hasPrefix:@"appicon"])return NO;
    if(path.pathComponents.count>1 && (path.pathComponents.count!=2 || ![path.pathComponents.firstObject.pathExtension isEqual:@"lproj"]))return NO;
    return PackageAssetPath(path) || [path rangeOfString:@"\\A[A-Za-z0-9_][A-Za-z0-9_ .-]{0,95}@[23]x[.](png|jpg|jpeg)\\z" options:NSRegularExpressionSearch].location!=NSNotFound;
}
static BOOL XcodeAssetsValid(NSDictionary *settings){
    NSDictionary *files=settings[@"xcodeAssets"];
    if(!files)return YES;
    if(![files isKindOfClass:NSDictionary.class] || files.count>2048)return NO;
    NSMutableSet *seen=[NSMutableSet set];
    NSUInteger total=0;
    for(NSString *file in files) @autoreleasepool {
        if(!XcodeAssetPath(file) || [seen containsObject:file.lowercaseString])return NO;
        [seen addObject:file.lowercaseString];
        NSString *encoded=files[file];
        if(![encoded isKindOfClass:NSString.class] || encoded.length>12*1024*1024)return NO;
        NSData *body=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
        if(!body || body.length>8*1024*1024 || (total+=body.length)>42*1024*1024)return NO;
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
    NSUInteger total=0,count=0;
    NSMutableSet *seen=[NSMutableSet set];
    for(NSString *name in groups){
        if(![name isKindOfClass:NSString.class] || !modules[name] ||
           [name rangeOfString:@"\\A[A-Za-z_][A-Za-z0-9_]{0,59}\\z" options:NSRegularExpressionSearch].location==NSNotFound)return NO;
        NSDictionary *files=groups[name];
        if(![files isKindOfClass:NSDictionary.class] || !files.count)return NO;
        for(NSString *file in files){
            if(!PackageAssetPath(file) || ++count>8192)return NO;
            NSString *key=[[name stringByAppendingPathComponent:file] lowercaseString];
            if([seen containsObject:key])return NO;
            [seen addObject:key];
            NSString *encoded=files[file];
            if(![encoded isKindOfClass:NSString.class] || encoded.length>12*1024*1024)return NO;
            NSData *data=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
            if(!data || data.length>8*1024*1024 || (total+=data.length)>24*1024*1024)return NO;
        }
    }
    return YES;
}
