#pragma once
#import <Foundation/Foundation.h>
#include <string.h>
static BOOL PMComponent(id name){
    return [name isKindOfClass:NSString.class] && [name length]<=180 &&
        [name rangeOfString:@"\\A[A-Za-z0-9_][A-Za-z0-9_.+-]*\\z" options:NSRegularExpressionSearch].location!=NSNotFound;
}
static BOOL PMArchive(NSData *data){
    return data.length>68 && !memcmp(data.bytes,"!<arch>\n",8);
}
static BOOL PMExtrasValid(NSDictionary *settings){
    id extras=settings[@"swiftExtras"];
    if(!extras)return YES;
    if(![extras isKindOfClass:NSDictionary.class] || ![settings[@"swiftPackages"] isKindOfClass:NSDictionary.class])return NO;
    for(NSString *module in extras){
        NSDictionary *item=extras[module];
        if(!PMComponent(module) || !settings[@"swiftPackages"][module] || ![item isKindOfClass:NSDictionary.class])return NO;
        NSDictionary *macros=item[@"macros"];
        if(macros && ![macros isKindOfClass:NSDictionary.class])return NO;
        for(NSString *name in macros){
            NSString *literal=macros[name];
            if(!PMComponent(name) || ![literal isKindOfClass:NSString.class] ||
               [literal rangeOfString:@"\\A(true|false|[0-9]{1,18})\\z" options:NSRegularExpressionSearch].location==NSNotFound)return NO;
        }
        NSArray *flags=item[@"defines"];
        if(flags && ![flags isKindOfClass:NSArray.class])return NO;
        for(NSString *flag in flags)if(!PMComponent(flag) || [flag rangeOfString:@"\\A[A-Za-z_][A-Za-z0-9_]*\\z" options:NSRegularExpressionSearch].location==NSNotFound)return NO;
        if(!item[@"archive"])continue;
        if(![item[@"archive"] isKindOfClass:NSString.class] || ![item[@"headers"] isKindOfClass:NSDictionary.class])return NO;
        if(![item[@"headers"] count] && ![item[@"swiftmodule"] isKindOfClass:NSString.class])return NO;
        if(item[@"swiftmodule"] && ![item[@"swiftmodule"] isKindOfClass:NSString.class])return NO;
        for(NSString *path in item[@"headers"]){
            if(![path isKindOfClass:NSString.class] || ![item[@"headers"][path] isKindOfClass:NSString.class])return NO;
            for(NSString *part in [path componentsSeparatedByString:@"/"])if(!PMComponent(part))return NO;
            if(![path.pathExtension isEqual:@"h"])return NO;
        }
    }
    return YES;
}
// Static thin iOS slices only. No downloaded code is loaded into the IDE.
static NSDictionary *PMReadBinary(NSURL *xc,NSString *module){
    if(![xc.pathExtension isEqual:@"xcframework"])return nil;
    NSDictionary *plist=[NSDictionary dictionaryWithContentsOfURL:[xc URLByAppendingPathComponent:@"Info.plist"]];
    if(![plist[@"AvailableLibraries"] isKindOfClass:NSArray.class])return nil;
    for(NSDictionary *row in plist[@"AvailableLibraries"]){
        if(![row isKindOfClass:NSDictionary.class] || ![row[@"SupportedPlatform"] isEqual:@"ios"] ||
            row[@"SupportedPlatformVariant"] || ![row[@"SupportedArchitectures"] isEqual:@[@"arm64"]])continue;
        NSString *identifier=row[@"LibraryIdentifier"],*library=row[@"LibraryPath"];
        if(!PMComponent(identifier) || !PMComponent(library))return nil;
        NSURL *slice=[xc URLByAppendingPathComponent:identifier isDirectory:YES];
        NSURL *file=[slice URLByAppendingPathComponent:library];
        NSURL *headers=nil,*swift=nil;
        if([library.pathExtension isEqual:@"framework"]){
            if(![library.stringByDeletingPathExtension isEqual:module])return nil;
            headers=[file URLByAppendingPathComponent:@"Headers" isDirectory:YES];
            swift=[file URLByAppendingPathComponent:[NSString stringWithFormat:@"Modules/%@.swiftmodule/arm64-apple-ios.swiftmodule",module]];
            file=[file URLByAppendingPathComponent:module];
        }else{
            if(![library.pathExtension isEqual:@"a"] || !PMComponent(row[@"HeadersPath"]))return nil;
            headers=[slice URLByAppendingPathComponent:row[@"HeadersPath"] isDirectory:YES];
        }
        NSData *ar=[NSData dataWithContentsOfURL:file];
        if(!PMArchive(ar))return nil;
        NSMutableDictionary *includes=[NSMutableDictionary dictionary];
        NSMutableDictionary *entry=[@{@"archive":[ar base64EncodedStringWithOptions:0],@"headers":includes} mutableCopy];
        NSData *sm=swift?[NSData dataWithContentsOfURL:swift]:nil;
        if(sm.length)entry[@"swiftmodule"]=[sm base64EncodedStringWithOptions:0];
        NSString *prefix=[headers.path stringByAppendingString:@"/"];
        for(NSURL *h in [NSFileManager.defaultManager enumeratorAtURL:headers includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil]){
            if(![h.pathExtension isEqual:@"h"] || ![h.path hasPrefix:prefix])continue;
            NSString *path=[h.path substringFromIndex:prefix.length];
            for(NSString *part in [path componentsSeparatedByString:@"/"])if(!PMComponent(part))return nil;
            NSData *body=[NSData dataWithContentsOfURL:h];if(!body)return nil;
            includes[path]=[body base64EncodedStringWithOptions:0];
        }
        if(sm.length || includes.count)return entry;
    }
    return nil;
}
static BOOL PMStageBinary(NSDictionary *entry,NSString *name,NSURL *modules,NSMutableArray *objects){
    NSData *ar=[[NSData alloc] initWithBase64EncodedString:entry[@"archive"] options:0];
    NSURL *archive=[modules URLByAppendingPathComponent:[name stringByAppendingString:@".a"]];
    if(!PMArchive(ar) || ![ar writeToURL:archive atomically:YES])return NO;
    [objects addObject:archive];
    NSURL *folder=[modules URLByAppendingPathComponent:name isDirectory:YES];
    NSURL *headers=[folder URLByAppendingPathComponent:@"include" isDirectory:YES];
    NSFileManager *fm=NSFileManager.defaultManager;
    for(NSString *path in entry[@"headers"]){
        NSURL *file=[headers URLByAppendingPathComponent:path];
        NSData *bytes=[[NSData alloc] initWithBase64EncodedString:entry[@"headers"][path] options:0];
        if(![fm createDirectoryAtURL:file.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nullptr] || ![bytes writeToURL:file atomically:YES])return NO;
    }
    if(entry[@"swiftmodule"]){
        NSData *sm=[[NSData alloc] initWithBase64EncodedString:entry[@"swiftmodule"] options:0];
        return sm.length && [sm writeToURL:[modules URLByAppendingPathComponent:[name stringByAppendingString:@".swiftmodule"]] atomically:YES];
    }
    NSString *map=[NSString stringWithFormat:@"module %@ { umbrella \"include\" export * }\n",name];
    return [map writeToURL:[folder URLByAppendingPathComponent:@"module.modulemap"] atomically:YES encoding:NSUTF8StringEncoding error:nullptr];
}
