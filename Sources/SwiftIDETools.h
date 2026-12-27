// Optional bundled native IDE tools; never load downloaded or private system frameworks.
#pragma once
#include <stdint.h>
#include <dlfcn.h>
#include <stdlib.h>
static NSURL *IDEToolBinary(NSString *name) {
    return [NSBundle.mainBundle.privateFrameworksURL URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.framework/%@",name,name]];
}
static BOOL HasIDETool(NSString *name){return [NSFileManager.defaultManager fileExistsAtPath:IDEToolBinary(name).path];}
static void *IDEToolHandle(NSString *name){return HasIDETool(name)?dlopen(IDEToolBinary(name).fileSystemRepresentation,RTLD_NOW|RTLD_LOCAL):nullptr;}
static NSString *NativeSwiftFormat(NSString *source,NSString **failure) {
    static void *handle=nullptr;
    if(!handle)handle=IDEToolHandle(@"IPMLXDFormatter");
    typedef int32_t (*Format)(const char *,const char *);
    Format format=handle?(Format)dlsym(handle,"ipmlxd_swift_format"):nullptr;
    if(!format){if(failure)*failure=@"Native swift-format is not bundled or could not load.";return nil;}
    NSData *input=[source dataUsingEncoding:NSUTF8StringEncoding];
    if(!input || input.length>2*1024*1024){if(failure)*failure=@"Source limit exceeded.";return nil;}
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *dir=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    if(![fm createDirectoryAtURL:dir withIntermediateDirectories:NO attributes:nil error:nullptr])return nil;
    NSURL *inputURL=[dir URLByAppendingPathComponent:@"Input.swift"],*out=[dir URLByAppendingPathComponent:@"Output.swift"];
    int rc=[input writeToURL:inputURL atomically:YES]?format(inputURL.fileSystemRepresentation,out.fileSystemRepresentation):1;
    NSString *result=rc==0?[NSString stringWithContentsOfURL:out encoding:NSUTF8StringEncoding error:nullptr]:nil;
    [fm removeItemAtURL:dir error:nullptr];
    if(!result && failure)*failure=@"swift-format rejected the source or could not write its result.";
    return result;
}
struct IPMLXDSourceKitVariant{uint64_t data[3];};
static NSDictionary *LocalSourceKit(NSDictionary<NSString *,NSString *> *sources,NSString *file,NSUInteger offset,NSURL *sdk,NSDictionary *settings,BOOL completion,NSURL *modules,NSString **failure) {
    static void *handle=nullptr;static BOOL initialized=NO;
    if(!handle)handle=IDEToolHandle(@"IPMLXDSourceKit");
    if(!handle){if(failure)*failure=@"SourceKit is not bundled or could not load.";return nil;}
    using Obj=void *;using UID=const void *;
#define SK(type,var,symbol) auto var=(type)dlsym(handle,symbol);if(!var){if(failure)*failure=@"SourceKit API is incomplete.";return nil;}
    SK(void(*)(void),init,"sourcekitd_initialize")
    SK(UID(*)(const char *),uid,"sourcekitd_uid_get_from_cstr")
    SK(Obj(*)(const UID *,const Obj *,size_t),dict,"sourcekitd_request_dictionary_create")
    SK(Obj(*)(const Obj *,size_t),array,"sourcekitd_request_array_create")
    SK(void(*)(Obj,UID,UID),setUID,"sourcekitd_request_dictionary_set_uid")
    SK(void(*)(Obj,UID,const char *),setString,"sourcekitd_request_dictionary_set_string")
    SK(void(*)(Obj,UID,int64_t),setInt,"sourcekitd_request_dictionary_set_int64")
    SK(void(*)(Obj,UID,Obj),setValue,"sourcekitd_request_dictionary_set_value")
    SK(void(*)(Obj,size_t,const char *),append,"sourcekitd_request_array_set_string")
    SK(void(*)(Obj),release,"sourcekitd_request_release")
    SK(Obj(*)(Obj),send,"sourcekitd_send_request_sync")
    SK(bool(*)(Obj),isError,"sourcekitd_response_is_error")
    SK(IPMLXDSourceKitVariant(*)(Obj),value,"sourcekitd_response_get_value")
    SK(char *(*)(IPMLXDSourceKitVariant),json,"sourcekitd_variant_json_description_copy")
    SK(char *(*)(Obj),description,"sourcekitd_response_description_copy")
    SK(void(*)(Obj),dispose,"sourcekitd_response_dispose")
#undef SK
    if(!initialized){init();initialized=YES;}
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *dir=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSURL *resources=[NSBundle.mainBundle URLForResource:@"SwiftResources" withExtension:nil];
    if(!resources || ![fm createDirectoryAtURL:dir withIntermediateDirectories:NO attributes:nil error:nullptr])return nil;
    NSMutableArray *args=[NSMutableArray arrayWithArray:@[@"-parse-as-library",@"-module-name",@"Demo",@"-target",@"arm64-apple-ios17.0",@"-sdk",sdk.path,@"-resource-dir",resources.path,@"-I",[sdk.path stringByAppendingPathComponent:@"usr/lib/swift"],@"-module-cache-path",[dir URLByAppendingPathComponent:@"cache"].path,@"-swift-version",[settings[@"language"] isEqual:@"6"]?@"6":@"5"]];
    AppendXcodeConditions(args,settings);
    if(sources[@"main.swift"])[args removeObject:@"-parse-as-library"];
    if(modules){
        [args addObjectsFromArray:@[@"-I",modules.path]];
        for(NSString *name in settings[@"swiftExtras"]){
            NSDictionary *entry=settings[@"swiftExtras"][name];
            if(entry[@"nativeSources"] || (entry[@"archive"] && !entry[@"swiftmodule"]))
                [args addObjectsFromArray:@[@"-I",[modules URLByAppendingPathComponent:name].path]];
        }
    }
    BOOL valid=sources.count && sources.count<=256 && sources[file]!=nil;NSUInteger total=0;
    for(NSString *name in [sources.allKeys sortedArrayUsingSelector:@selector(compare:)]){
        NSData *data=[sources[name] dataUsingEncoding:NSUTF8StringEncoding];
        if(!SwiftFilenameValid(name) || !data || data.length>2*1024*1024 || (total+=data.length)>8*1024*1024){valid=NO;break;}
        NSURL *dest=[dir URLByAppendingPathComponent:name];if(![data writeToURL:dest atomically:YES]){valid=NO;break;}
        if([name.pathExtension isEqual:@"swift"])[args addObject:dest.path];
    }
    if(sources[@"Bridging.h"])[args addObjectsFromArray:@[@"-import-objc-header",[dir URLByAppendingPathComponent:@"Bridging.h"].path]];
    NSDictionary *result=nil;
    if(valid){
        Obj request=dict(nullptr,nullptr,0), compilerArgs=array(nullptr,0);
        if(request && compilerArgs){
            for(NSString *arg in args)append(compilerArgs,(size_t)-1,arg.UTF8String);
            setUID(request,uid("key.request"),uid(completion?"source.request.codecomplete":"source.request.cursorinfo"));
            setString(request,uid("key.sourcefile"),[dir URLByAppendingPathComponent:file].fileSystemRepresentation);
            setInt(request,uid("key.offset"),(int64_t)offset);
            setValue(request,uid("key.compilerargs"),compilerArgs);
            Obj response=send(request);
            if(response){
                BOOL err=isError(response);char *raw=err?description(response):json(value(response));
                if(raw){
                    if(err){if(failure)*failure=[NSString stringWithUTF8String:raw];}
                    else {NSData *data=[NSData dataWithBytes:raw length:strlen(raw)];id parsed=[NSJSONSerialization JSONObjectWithData:data options:0 error:nullptr];if([parsed isKindOfClass:NSDictionary.class])result=parsed;}
                    free(raw);
                }
                dispose(response);
            }
        }
        if(compilerArgs)release(compilerArgs);if(request)release(request);
    }
    if(result && !completion){
        id path=result[@"key.filepath"];
        if([path isKindOfClass:NSString.class]){
            NSString *name=[path lastPathComponent];
            if(sources[name] && [[path stringByStandardizingPath] isEqual:[[dir URLByAppendingPathComponent:name].path stringByStandardizingPath]]){
                NSMutableDictionary *mapped=[result mutableCopy];mapped[@"ipmlxd.localfile"]=name;result=mapped;
            }
        }
    }
    [fm removeItemAtURL:dir error:nullptr];if(!result && failure && !*failure)*failure=@"SourceKit returned no usable result.";
    return result;
}
