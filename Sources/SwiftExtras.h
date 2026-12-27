#pragma once
#import <Foundation/Foundation.h>
#include <string.h>
#include "AppleSlice.hpp"
static BOOL PMComponent(id name){
    return [name isKindOfClass:NSString.class] && [name length]<=180 &&
        [name rangeOfString:@"\\A[A-Za-z0-9_][A-Za-z0-9_.+-]*\\z" options:NSRegularExpressionSearch].location!=NSNotFound;
}
static BOOL PMArchive(NSData *data){
    return data.length>68 && !memcmp(data.bytes,"!<arch>\n",8);
}
static BOOL PMDynamicImage(NSData *bytes,NSString *module){
    localpm::Image img{(const uint8_t *)bytes.bytes,bytes.length};
    return img.iosFramework(module.UTF8String);
}
static BOOL PMResourcePath(NSString *path,NSString *module){
    if(![path isKindOfClass:NSString.class] || path.length>800 || [path caseInsensitiveCompare:module]==NSOrderedSame)return NO;
    for(NSString *part in [path componentsSeparatedByString:@"/"]){
        if(!part.length || [part isEqual:@"."] || [part isEqual:@".."] ||
           [part rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound ||
           [part containsString:@"\\"] || [part containsString:@":"] ||
           [@[@"_codesignature",@"headers",@"privateheaders",@"modules"] containsObject:part.lowercaseString] ||
           [@[@"dylib",@"framework",@"appex",@"app"] containsObject:part.pathExtension.lowercaseString])return NO;
    }
    return YES;
}
static BOOL PMFrameworkInfo(NSData *raw,NSString *module){
    id plist=raw?[NSPropertyListSerialization propertyListWithData:raw options:NSPropertyListImmutable format:nullptr error:nullptr]:nil;
    return [plist isKindOfClass:NSDictionary.class] && [plist[@"CFBundleExecutable"] isEqual:module] &&
        [plist[@"CFBundlePackageType"] isEqual:@"FMWK"] && PMComponent(plist[@"CFBundleIdentifier"]);
}
static BOOL PMEmbedFrameworks(NSMutableDictionary *entries,NSDictionary *settings){
    for(NSString *name in settings[@"swiftExtras"]){
        NSDictionary *item=settings[@"swiftExtras"][name],*files=item[@"frameworkFiles"];
        if(!files)continue;
        NSString *root=[NSString stringWithFormat:@"Payload/Demo.app/Frameworks/%@.framework/",name];
        NSData *binary=[[NSData alloc] initWithBase64EncodedString:item[@"archive"] options:0];
        if(!PMDynamicImage(binary,name))return NO;
        entries[[root stringByAppendingString:name]]=binary;
        for(NSString *path in files){
            NSData *bytes=[[NSData alloc] initWithBase64EncodedString:files[path] options:0];
            if(!bytes || !PMResourcePath(path,name))return NO;
            entries[[root stringByAppendingString:path]]=bytes;
        }
        if(!PMFrameworkInfo(entries[[root stringByAppendingString:@"Info.plist"]],name))return NO;
    }
    return YES;
}
static BOOL PMNativePath(id path){
    if(![path isKindOfClass:NSString.class] || ![path length] || [path length]>512)return NO;
    for(NSString *part in [path componentsSeparatedByString:@"/"])if(!PMComponent(part))return NO;
    return YES;
}
static BOOL PMUnit(NSString *path){
    return [@[@"c",@"cc",@"cpp",@"cxx",@"m",@"mm"] containsObject:path.pathExtension];
}
static BOOL PMHeader(NSString *path){
    return [@[@"h",@"hpp",@"hh",@"hxx",@"inc",@"inl"] containsObject:path.pathExtension];
}
static BOOL PMExtrasValid(NSDictionary *settings){
    id extras=settings[@"swiftExtras"];
    if(!extras)return YES;
    if(![extras isKindOfClass:NSDictionary.class] || ![settings[@"swiftPackages"] isKindOfClass:NSDictionary.class])return NO;
    NSUInteger nativeBytes=0;
    for(NSString *module in extras){
        NSDictionary *item=extras[module];
        if(!PMComponent(module) || !settings[@"swiftPackages"][module] || ![item isKindOfClass:NSDictionary.class])return NO;
        NSDictionary *native=item[@"nativeSources"];
        if(native){
            if(item[@"archive"] || ![native isKindOfClass:NSDictionary.class] || !native.count || native.count>2048 ||
               (![item[@"publicHeadersPath"] isEqual:@"."] && !PMNativePath(item[@"publicHeadersPath"])))return NO;
            NSMutableSet *seen=[NSMutableSet set];
            for(NSString *path in native){
                if(!PMNativePath(path) || (!PMUnit(path) && !PMHeader(path)) || [seen containsObject:path.lowercaseString] ||
                   ![native[path] isKindOfClass:NSString.class] || (nativeBytes+=[native[path] lengthOfBytesUsingEncoding:NSUTF8StringEncoding])>32*1024*1024)return NO;
                [seen addObject:path.lowercaseString];
            }
        }
        NSDictionary *macros=item[@"macros"];
        if(macros && ![macros isKindOfClass:NSDictionary.class])return NO;
        for(NSString *name in macros){
            NSString *literal=macros[name];
            if(!PMComponent(name) || ![literal isKindOfClass:NSString.class] ||
               [literal rangeOfString:@"\\A(true|false|[0-9]{1,18}|@identity|@description|@stringify)\\z" options:NSRegularExpressionSearch].location==NSNotFound)return NO;
        }
        for(NSString *key in @[@"dependencies",@"requiredTargets",@"usesProducts",@"providesProducts",@"packageNames"]){
            if(!item[key])continue;
            if(![item[key] isKindOfClass:NSArray.class])return NO;
            for(id name in item[key])if(![name isKindOfClass:NSString.class] || ![name length] || [name length]>256)return NO;
        }
        for(NSString *base in @[@"defines",@"cDefines",@"cxxDefines",@"cPaths",@"cxxPaths",@"experimental",@"upcoming",@"frameworks",@"libraries"]){
            for(NSString *suffix in @[@"",@"Debug",@"Release"]){
                NSArray *values=item[[base stringByAppendingString:suffix]];
                if(!values)continue;
                if(![values isKindOfClass:NSArray.class])return NO;
                BOOL link=[base isEqual:@"frameworks"] || [base isEqual:@"libraries"];
                for(NSString *v in values){
                    if([base hasSuffix:@"Paths"]){if(![v isEqual:@"."] && !PMNativePath(v))return NO;continue;}
                    if([base hasSuffix:@"Defines"]){
                        if(![v isKindOfClass:NSString.class] || v.length>512 || [v rangeOfString:@"\\A[A-Za-z_][A-Za-z0-9_]*(=[^\\r\\n\\x00]*)?\\z" options:NSRegularExpressionSearch].location==NSNotFound)return NO;
                        continue;
                    }
                    if(!PMComponent(v) || (!link && [v rangeOfString:@"\\A[A-Za-z_][A-Za-z0-9_]*\\z" options:NSRegularExpressionSearch].location==NSNotFound))return NO;
                }
            }
        }
        if(item[@"frameworkFiles"]){
            NSDictionary *files=item[@"frameworkFiles"];
            if(![files isKindOfClass:NSDictionary.class] || !files[@"Info.plist"] || !item[@"archive"])return NO;
            NSMutableSet *seen=[NSMutableSet set];
            for(NSString *path in files){
                if(!PMResourcePath(path,module) || ![files[path] isKindOfClass:NSString.class] || [seen containsObject:path.lowercaseString])return NO;
                [seen addObject:path.lowercaseString];
            }
        }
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
// Select the device slice before staging. No downloaded code is loaded into the IDE.
static NSDictionary *PMReadBinary(NSURL *xc,NSString *module){
    if(![xc.pathExtension isEqual:@"xcframework"])return nil;
    NSDictionary *plist=[NSDictionary dictionaryWithContentsOfURL:[xc URLByAppendingPathComponent:@"Info.plist"]];
    if(![plist[@"AvailableLibraries"] isKindOfClass:NSArray.class])return nil;
    for(NSDictionary *row in plist[@"AvailableLibraries"]){
        if(![row isKindOfClass:NSDictionary.class] || ![row[@"SupportedPlatform"] isEqual:@"ios"] ||
            row[@"SupportedPlatformVariant"] || ![row[@"SupportedArchitectures"] isKindOfClass:NSArray.class] || ![row[@"SupportedArchitectures"] containsObject:@"arm64"])continue;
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
        NSData *ar=[NSData dataWithContentsOfURL:file options:NSDataReadingMappedIfSafe error:nullptr];
        localpm::Image raw{(const uint8_t *)ar.bytes,ar.length};
        auto arm=raw.arm64();
        if(!arm.size)return nil;
        if(arm.size!=raw.size)ar=[NSData dataWithBytes:arm.p length:arm.size];
        BOOL dynamic=!PMArchive(ar);
        if(dynamic && (![library.pathExtension isEqual:@"framework"] || !PMDynamicImage(ar,module)))return nil;
        NSMutableDictionary *includes=[NSMutableDictionary dictionary];
        NSMutableDictionary *entry=[@{@"archive":[ar base64EncodedStringWithOptions:0],@"headers":includes} mutableCopy];
        if(dynamic){
            NSURL *base=file.URLByDeletingLastPathComponent;
            NSString *root=[base.path stringByAppendingString:@"/"];
            NSMutableDictionary *files=[NSMutableDictionary dictionary];
            for(NSURL *asset in [NSFileManager.defaultManager enumeratorAtURL:base includingPropertiesForKeys:@[NSURLIsRegularFileKey] options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil]){
                NSNumber *regular=nil;
                if(![asset getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nullptr] || !regular.boolValue || ![asset.path hasPrefix:root])continue;
                NSString *path=[asset.path substringFromIndex:root.length];
                if([path isEqual:module] || [@[@"Headers",@"PrivateHeaders",@"Modules",@"_CodeSignature"] containsObject:path.pathComponents.firstObject])continue;
                if(!PMResourcePath(path,module))return nil;
                NSData *body=[NSData dataWithContentsOfURL:asset];if(!body)return nil;
                files[path]=[body base64EncodedStringWithOptions:0];
            }
            if(!files[@"Info.plist"] || !PMFrameworkInfo([NSData dataWithContentsOfURL:[base URLByAppendingPathComponent:@"Info.plist"]],module))return nil;
            entry[@"frameworkFiles"]=files;
        }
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
    BOOL dynamic=entry[@"frameworkFiles"]!=nil;
    NSURL *archive=[modules URLByAppendingPathComponent:[name stringByAppendingString:dynamic?@".dylib":@".a"]];
    if(!(dynamic?PMDynamicImage(ar,name):PMArchive(ar)) || ![ar writeToURL:archive atomically:YES])return NO;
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


static NSArray *PMOptions(NSDictionary *settings,NSString *module,NSString *key){
    NSDictionary *values=settings[@"swiftExtras"][module];
    NSString *configuration=[settings[@"configuration"] isEqual:@"Release"]?@"Release":@"Debug";
    NSArray *base=values[key] ?: @[];
    return [base arrayByAddingObjectsFromArray:values[[key stringByAppendingString:configuration]] ?: @[]];
}
