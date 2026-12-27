#pragma once
#import <Foundation/Foundation.h>

// The local importer supports flat data assets and localized strings. Xcode
// handles targets requiring asset compilers, custom directory rules or plugins.
static BOOL PackageAssetPath(NSString *path){
    if(![path isKindOfClass:NSString.class] || path.length>150)return NO;
    NSString *pattern=@"\\A(?:[A-Za-z0-9_-]{1,32}[.]lproj/)?[A-Za-z0-9_][A-Za-z0-9_ .-]{0,95}[.](png|jpg|jpeg|gif|json|txt|html|css|mp3|wav|ttf|otf|pdf|plist|strings|stringsdict|csv|xml|dat|svg)\\z";
    return ![path.lastPathComponent.lowercaseString isEqual:@"info.plist"] &&
        [path rangeOfString:pattern options:NSRegularExpressionSearch|NSCaseInsensitiveSearch].location!=NSNotFound;
}
static BOOL PackageAssetsValid(NSDictionary *settings){
    NSDictionary *groups=settings[@"swiftAssets"],*modules=settings[@"swiftPackages"];
    if(!groups)return YES;
    if(![groups isKindOfClass:NSDictionary.class] || groups.count>8 || ![modules isKindOfClass:NSDictionary.class])return NO;
    NSUInteger total=0,count=0;
    NSMutableSet *seen=[NSMutableSet set];
    for(NSString *name in groups){
        if(![name isKindOfClass:NSString.class] || !modules[name] ||
           [name rangeOfString:@"\\A[A-Za-z_][A-Za-z0-9_]{0,59}\\z" options:NSRegularExpressionSearch].location==NSNotFound)return NO;
        NSDictionary *files=groups[name];
        if(![files isKindOfClass:NSDictionary.class] || !files.count)return NO;
        for(NSString *file in files){
            if(!PackageAssetPath(file) || ++count>48)return NO;
            NSString *key=[[name stringByAppendingPathComponent:file] lowercaseString];
            if([seen containsObject:key])return NO;
            [seen addObject:key];
            NSString *encoded=files[file];
            if(![encoded isKindOfClass:NSString.class] || encoded.length>1400000)return NO;
            NSData *data=[[NSData alloc] initWithBase64EncodedString:encoded options:0];
            if(!data || data.length>1024*1024 || (total+=data.length)>2*1024*1024)return NO;
        }
    }
    return YES;
}
