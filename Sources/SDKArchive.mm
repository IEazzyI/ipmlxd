#include "SwiftExtras.h"
#include "LocalManifest.hpp"
#include "SwiftPackageResources.h"
#import <Foundation/Foundation.h>
#include <zlib.h>
#include <stdint.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>

extern BOOL SDKIsValid(NSURL *);
static constexpr uint64_t MaxArchive = 512ULL * 1024 * 1024;
static constexpr uint64_t MaxTotal = 1536ULL * 1024 * 1024;
static constexpr uint32_t MaxEntry = 128U * 1024 * 1024;

static uint16_t R16(const uint8_t *p) { return p[0] | ((uint16_t)p[1] << 8); }
static uint32_t R32(const uint8_t *p) { return R16(p) | ((uint32_t)R16(p+2) << 16); }
static BOOL Fits(uint64_t offset, uint64_t size, uint64_t limit) {
    return offset <= limit && size <= limit-offset;
}
static BOOL Fail(NSString **reason, NSString *message) {
    if (reason) *reason = message;
    return NO;
}
static BOOL SafePath(NSString *name) {
    if (!name.length || name.length > 1024 || [name hasPrefix:@"/"] ||
        [name containsString:@"\\"] || [name containsString:@":"] ||
        [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) return NO;
    for (NSString *part in [name componentsSeparatedByString:@"/"])
        if (!part.length || [part isEqualToString:@"."] || [part isEqualToString:@".."]) return NO;
    return YES;
}
static BOOL Inside(NSString *path, NSString *root) {
    return [path isEqualToString:root] || [path hasPrefix:[root stringByAppendingString:@"/"]];
}
static NSString *RealPath(NSString *path) {
    char *p = realpath(path.fileSystemRepresentation, nullptr);
    if (!p) return nil;
    NSString *s = [NSString stringWithUTF8String:p]; free(p); return s;
}
static uint64_t R64(const uint8_t *p){return R32(p)|((uint64_t)R32(p+4)<<32);}
static BOOL ExpandEntry(NSURL *dest,const uint8_t *input,uint64_t packed,uint64_t plain,
                        uint16_t method,uint32_t crc,NSString **reason){
    int fd=open(dest.fileSystemRepresentation,O_CREAT|O_EXCL|O_WRONLY|O_NOFOLLOW,0600);
    if(fd<0)return Fail(reason,[NSString stringWithUTF8String:strerror(errno)]);
    uint32_t checksum=0;
    uint64_t written=0;
    int ioError=0;
    auto writePart=[&](const uint8_t *bytes,size_t size){
        if(size>plain-written)return false;
        checksum=(uint32_t)crc32(checksum,bytes,(uInt)size);
        while(size){
            ssize_t n=write(fd,bytes,size);
            if(n<0 && errno==EINTR)continue;
            if(n<=0){ioError=errno ?: EIO;return false;}
            size-=n;written+=n;bytes+=n;
        }
        return true;
    };
    BOOL ok=YES;
    if(!method){
        ok=plain==packed;
        while(ok && written<plain)ok=writePart(input+written,(size_t)MIN(plain-written,1024*1024));
    }else{
        z_stream z={};
        ok=inflateInit2(&z,-MAX_WBITS)==Z_OK;
        if(ok){
            uint8_t buffer[32768];uint64_t sent=0;
            for(;;){
                if(!z.avail_in && sent<packed){
                    z.next_in=(Bytef *)(input+sent);z.avail_in=(uInt)MIN(packed-sent,1024*1024);sent+=z.avail_in;
                }
                z.next_out=buffer;z.avail_out=sizeof(buffer);
                int status=inflate(&z,Z_NO_FLUSH);
                if(!writePart(buffer,sizeof(buffer)-z.avail_out)){ok=NO;break;}
                if(status==Z_STREAM_END){ok=sent==packed && !z.avail_in;break;}
                if(status!=Z_OK){ok=NO;break;}
            }
            inflateEnd(&z);
        }
    }
    if(close(fd)!=0)ioError=errno;
    if(!ok || ioError || written!=plain || checksum!=crc){
        unlink(dest.fileSystemRepresentation);
        return Fail(reason,ioError?[NSString stringWithUTF8String:strerror(ioError)]:@"ZIP size, stream or CRC mismatch.");
    }
    return YES;
}
static BOOL Extract(NSURL *archive, NSURL *root, NSMutableArray<NSURL *> *links, NSString **reason, BOOL project=NO) {
    NSNumber *size = nil;
    if (![archive getResourceValue:&size forKey:NSURLFileSizeKey error:nullptr] ||
        (!project && size.unsignedLongLongValue>MaxArchive))return Fail(reason,@"Archive unavailable or SDK too large.");
    NSData *data=[NSData dataWithContentsOfURL:archive options:NSDataReadingMappedIfSafe error:nullptr];
    if(!data || data.length<22 || (!project && data.length>MaxArchive))return Fail(reason,@"Invalid ZIP size.");
    const uint8_t *p = (const uint8_t *)data.bytes;
    uint64_t n = data.length, end = n-22, low = n > 65557 ? n-65557 : 0;
    for (;;) {
        if (R32(p+end)==0x06054b50 && end+22+R16(p+end+20)==n) break;
        if (end==low) return Fail(reason, @"ZIP end record missing.");
        --end;
    }
    uint64_t count=R16(p+end+10),cdSize=R32(p+end+12),cd=R32(p+end+16);
    if(R16(p+end+4) || R16(p+end+6) || R16(p+end+8)!=count)return Fail(reason,@"Multi-volume ZIP is unsupported.");
    if(end>=20 && R32(p+end-20)==0x07064b50){
        uint64_t record=R64(p+end-12);
        if(R32(p+end-16) || R32(p+end-4)!=1 || !Fits(record,56,end-20) || R32(p+record)!=0x06064b50 ||
           R64(p+record+4)!=end-20-record-12 || R32(p+record+16) || R32(p+record+20) ||
           R64(p+record+24)!=R64(p+record+32))return Fail(reason,@"Invalid ZIP64 directory.");
        count=R64(p+record+32);cdSize=R64(p+record+40);cd=R64(p+record+48);end=record;
    }
    if(!count || count>cdSize/46 || !Fits(cd,cdSize,end) || cd+cdSize!=end)return Fail(reason,@"Invalid ZIP directory.");
    NSNumber *available=nil;
    [root getResourceValue:&available forKey:NSURLVolumeAvailableCapacityKey error:nullptr];
    uint64_t budget=available?available.unsignedLongLongValue:UINT64_MAX;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSMutableArray<NSDictionary *> *pending = [NSMutableArray array];
    uint64_t pos=cd, total=0;
    for (uint64_t i=0; i<count; ++i) {
        @autoreleasepool {
            if (!Fits(pos,46,end) || R32(p+pos)!=0x02014b50) return Fail(reason, @"Invalid central directory.");
            const uint8_t *h=p+pos;
            uint16_t flags=R16(h+8), method=R16(h+10), nl=R16(h+28), xl=R16(h+30), cl=R16(h+32);
            uint32_t crc=R32(h+16);uint64_t packed=R32(h+20), plain=R32(h+24), off=R32(h+42);
            uint16_t kind=(R32(h+38)>>16)&0170000;
            uint64_t next=pos+46+nl+xl+cl;
            if(next>end || R16(h+34) || (flags & ~(uint16_t)0x080e) || (method!=0 && method!=8) || !nl)
                return Fail(reason,@"Unsupported ZIP entry.");
            if(packed==UINT32_MAX || plain==UINT32_MAX || off==UINT32_MAX){
                uint64_t cursor=pos+46+nl,limit=cursor+xl;
                bool found=false;
                while(Fits(cursor,4,limit)){
                    uint16_t type=R16(p+cursor),length=R16(p+cursor+2);cursor+=4;
                    if(!Fits(cursor,length,limit))return Fail(reason,@"Invalid ZIP extra field.");
                    if(type==1){
                        uint64_t stop=cursor+length;
                        auto read=[&](uint64_t &value){
                            if(value!=UINT32_MAX)return true;
                            if(!Fits(cursor,8,stop))return false;
                            value=R64(p+cursor);cursor+=8;return true;
                        };
                        found=read(plain) && read(packed) && read(off);break;
                    }
                    cursor+=length;
                }
                if(!found)return Fail(reason,@"Missing ZIP64 entry sizes.");
            }
            if(!project && (plain>MaxEntry || plain>MaxTotal-total))return Fail(reason,@"SDK extraction size limit exceeded.");
            if(plain>budget-total)return Fail(reason,@"Недостаточно места для распаковки проекта.");
            NSString *name=[[NSString alloc] initWithBytes:h+46 length:nl encoding:NSUTF8StringEncoding];
            BOOL directory=[name hasSuffix:@"/"] || kind==0040000;
            BOOL symlink=kind==0120000;
            if (project && symlink) return Fail(reason,@"Project ZIP cannot contain symbolic links.");
            if ([name hasSuffix:@"/"]) name=[name substringToIndex:name.length-1];
            if (!SafePath(name) || (kind && kind!=0040000 && kind!=0100000 && !symlink) ||
                (directory && (plain || symlink))) return Fail(reason, @"Unsafe ZIP path or file type.");
            NSString *key=[[name precomposedStringWithCanonicalMapping] lowercaseString];
            if ([seen containsObject:key]) return Fail(reason, @"Duplicate ZIP path.");
            [seen addObject:key];
            if (!Fits(off,30,cd) || R32(p+off)!=0x04034b50) return Fail(reason, @"Invalid local header.");
            const uint8_t *l=p+off;
            uint16_t localNL=R16(l+26), localXL=R16(l+28);
            uint64_t start=(uint64_t)off+30+localNL+localXL;
            if (R16(l+6)!=flags || R16(l+8)!=method || localNL!=nl ||
                !Fits((uint64_t)off+30,localNL,cd) || memcmp(l+30,h+46,nl) ||
                !Fits(start,packed,cd)) return Fail(reason, @"ZIP header mismatch.");
            pos=next; total+=plain;
            if ([name isEqualToString:@"__MACOSX"] || [name hasPrefix:@"__MACOSX/"] ||
                [name.lastPathComponent isEqualToString:@".DS_Store"]) continue;
            NSURL *dest=[root URLByAppendingPathComponent:name isDirectory:directory];
            NSError *err=nil;
            if (directory) {
                if (![fm createDirectoryAtURL:dest withIntermediateDirectories:YES attributes:nil error:&err])
                    return Fail(reason, err.localizedDescription);
                continue;
            }
            if (![fm createDirectoryAtURL:[dest URLByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:&err])
                return Fail(reason,err.localizedDescription);
            if(!symlink){
                if(!ExpandEntry(dest,p+start,packed,plain,method,crc,reason))return NO;
                continue;
            }
            if (packed>UINT32_MAX || plain>4096) return Fail(reason,@"Invalid symbolic link.");
            NSMutableData *body=[NSMutableData dataWithLength:MAX(plain,1ULL)];
            if (method==0) {
                if (packed!=plain) return Fail(reason,@"Stored ZIP size mismatch.");
                if (plain) memcpy(body.mutableBytes,p+start,plain);
            } else {
                z_stream z={}; z.next_in=(Bytef *)(p+start); z.avail_in=(uInt)packed;
                z.next_out=(Bytef *)body.mutableBytes; z.avail_out=(uInt)body.length;
                if (inflateInit2(&z,-MAX_WBITS)!=Z_OK) return Fail(reason,@"Cannot initialize inflater.");
                int status=inflate(&z,Z_FINISH);
                BOOL good=status==Z_STREAM_END && z.total_out==plain && z.total_in==packed;
                inflateEnd(&z);
                if (!good) return Fail(reason,@"Invalid compressed ZIP data.");
            }
            body.length=plain;
            if ((uint32_t)crc32(0,(const Bytef *)body.bytes,(uInt)plain)!=crc) return Fail(reason,@"ZIP CRC mismatch.");
            if (symlink) {
                NSString *target=[[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
                if (!target.length || [target hasPrefix:@"/"] || [target containsString:@"\\"] ||
                    [target rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound)
                    return Fail(reason,@"Unsafe symbolic link target.");
                NSString *lexical=[[dest.URLByDeletingLastPathComponent.path stringByAppendingPathComponent:target] stringByStandardizingPath];
                if (!Inside(lexical,root.path.stringByStandardizingPath)) return Fail(reason,@"Symbolic link escapes archive.");
                [pending addObject:@{@"url":dest,@"target":target}];
            }
        }
    }
    if (pos!=end) return Fail(reason,@"Central directory length mismatch.");
    // No archive file writes after creating links; each parent must be a real directory.
    NSString *realRoot=RealPath(root.path);
    if (!realRoot) return Fail(reason,@"Cannot resolve staging directory.");
    for (NSDictionary *entry in pending) {
        NSURL *dest=entry[@"url"]; NSString *parent=RealPath(dest.URLByDeletingLastPathComponent.path);
        NSString *rootPath = root.path.stringByStandardizingPath;
        NSString *parentPath = dest.URLByDeletingLastPathComponent.path.stringByStandardizingPath;
        if (!Inside(parentPath,rootPath)) return Fail(reason,@"Symbolic link parent escapes staging.");
        NSString *expected=[realRoot stringByAppendingString:[parentPath substringFromIndex:rootPath.length]];
        if (!parent || ![parent isEqualToString:expected]) return Fail(reason,@"Symbolic link parent is not a real directory.");
        NSError *err=nil;
        if (![fm createSymbolicLinkAtPath:dest.path withDestinationPath:entry[@"target"] error:&err])
            return Fail(reason,err.localizedDescription);
        [links addObject:dest];
    }
    for (NSURL *link in links) {
        NSString *resolved=RealPath(link.path);
        if (!resolved || !Inside(resolved,realRoot)) return Fail(reason,@"Symbolic link is dangling or escapes archive.");
    }
    return YES;
}

NSURL *InstallSDKArchive(NSURL *archive, NSURL *root, NSString **reason) {
    NSFileManager *fm=NSFileManager.defaultManager;
    NSError *err=nil;
    if (![fm createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:&err]) {
        Fail(reason,err.localizedDescription); return nil;
    }
    NSURL *stage=[root URLByAppendingPathComponent:[@"stage-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSURL *dest=[root URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    if (![fm createDirectoryAtURL:stage withIntermediateDirectories:NO attributes:nil error:&err]) {
        Fail(reason,err.localizedDescription); return nil;
    }
    NSMutableArray<NSURL *> *links=[NSMutableArray array];
    NSURL *sdk=nil;
    if (Extract(archive,stage,links,reason)) {
        if (SDKIsValid(stage)) sdk=stage;
        else {
            for (NSURL *child in [fm contentsOfDirectoryAtURL:stage includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nullptr]) {
                if (SDKIsValid(child)) {
                    if (sdk) { sdk=nil; Fail(reason,@"Archive contains multiple SDKs."); break; }
                    sdk=child;
                }
            }
        }
        if (!sdk) Fail(reason,@"No valid device iPhoneOS SDK at archive root or one folder below it.");
        if (sdk) {
            NSString *realSDK=RealPath(sdk.path);
            NSString *realStage=RealPath(stage.path);
            // NSURL directory paths may have trailing separators or different
            // /var versus /private/var spellings. Check the actual directory
            // with lstat, then compare resolved paths inside the staging root.
            struct stat st = {};
            NSString *sdkPath = sdk.path.stringByStandardizingPath;
            if (!realSDK || !realStage || !Inside(realSDK,realStage) ||
                lstat(sdkPath.fileSystemRepresentation, &st) != 0 || !S_ISDIR(st.st_mode)) {
                Fail(reason,@"SDK directory must not be a symbolic link."); sdk=nil;
            }
            for (NSURL *link in links) {
                if (!sdk) break;
                if (Inside(link.path.stringByStandardizingPath,sdkPath) && !Inside(RealPath(link.path) ?: @"",realSDK)) {
                    Fail(reason,@"SDK symbolic link points outside SDK."); sdk=nil; break;
                }
            }
        }
        if (sdk && [fm moveItemAtURL:sdk toURL:dest error:&err]) {
            if (SDKIsValid(dest)) {
                [dest setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nullptr];
                [fm removeItemAtURL:stage error:nullptr];
                return dest;
            }
            Fail(reason,@"SDK failed validation after installation.");
        } else if (sdk) Fail(reason,err.localizedDescription);
    }
    [fm removeItemAtURL:stage error:nullptr]; [fm removeItemAtURL:dest error:nullptr];
    return nil;
}

extern NSDictionary *DefaultProjectSettings(void);
extern BOOL ProjectSettingsValid(NSDictionary *);
extern BOOL ProjectFileNameValid(NSString *);
static NSDictionary *ReadFlatProject(NSURL *stage,NSString **reason){
    NSFileManager *fm=NSFileManager.defaultManager;
    NSDictionary *result=nil;
    NSMutableDictionary *sources=[NSMutableDictionary dictionary];
    BOOL ok=YES;
    for (NSURL *file in [fm contentsOfDirectoryAtURL:stage includingPropertiesForKeys:@[NSURLIsRegularFileKey] options:0 error:nullptr]) {
        NSString *name=file.lastPathComponent;
        if ([name isEqualToString:@"project.json"]) continue;
        NSNumber *regular=nil;
        [file getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nullptr];
        if (!regular.boolValue || !ProjectFileNameValid(name)) { ok=NO; break; }
        NSString *source=[NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nullptr];
        if (!source) { ok=NO; break; }
        sources[name]=source;
    }
    NSData *data=[NSData dataWithContentsOfURL:[stage URLByAppendingPathComponent:@"project.json"]];
    id settings=data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nullptr] : nil;
    if (ok && sources[@"main.m"] && [settings isKindOfClass:NSDictionary.class] && ProjectSettingsValid(settings))
        result=@{@"sources":sources,@"settings":settings};
    else Fail(reason,@"Invalid project ZIP: expected main.m, flat .m/.h files and project.json.");
    return result;
}
NSDictionary *ReadProjectZIP(NSURL *archive, NSString **reason) {
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *stage=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    if (![fm createDirectoryAtURL:stage withIntermediateDirectories:NO attributes:nil error:nullptr]) {
        Fail(reason,@"Cannot create import staging directory."); return nil;
    }
    NSDictionary *result=nil;
    if (Extract(archive,stage,[NSMutableArray array],reason,YES)) {
        result=ReadFlatProject(stage,reason);
    }
    [fm removeItemAtURL:stage error:nullptr];
    return result;
}

// Source-only Xcode importer. Never execute Xcode build phases or read outside
// the privately extracted archive. Only one iOS application target is accepted.
static NSDictionary *PDict(id v) { return [v isKindOfClass:NSDictionary.class] ? v : nil; }
static NSArray *PArray(id v) { return [v isKindOfClass:NSArray.class] ? v : @[]; }
static NSString *PString(id v) { return [v isKindOfClass:NSString.class] ? v : nil; }
static NSURL *XcodePath(NSDictionary *node, NSURL *parent, NSURL *base) {
    NSString *tree=PString(node[@"sourceTree"]) ?: @"<group>";
    NSURL *root=[tree isEqualToString:@"<group>"] ? parent : [tree isEqualToString:@"SOURCE_ROOT"] ? base : nil;
    if (!root) return nil;
    NSString *path=PString(node[@"path"]);
    if (!path.length) return root;
    if ([path hasPrefix:@"/"] || [path containsString:@"$("] || [path containsString:@"${"] || [path containsString:@"\\"]) return nil;
    // Both roots belong to a private, symlink-free import. Normalize components
    // without resolving /var aliases differently for missing source files.
    NSURL *resolved=root;
    for(NSString *part in path.pathComponents){
        if([part isEqual:@"."])continue;
        if([part isEqual:@".."]){
            if([resolved.path isEqual:base.path])return nil;
            resolved=resolved.URLByDeletingLastPathComponent;
        }else{
            if(!SafePath(part))return nil;
            resolved=[resolved URLByAppendingPathComponent:part];
        }
    }
    if(!Inside(resolved.path,base.path))return nil;
    return resolved;
}
static BOOL MapXcodeGroup(NSString *key, NSURL *parent, NSURL *base, NSDictionary *objects, NSMutableDictionary *paths, NSMutableSet *visited, NSUInteger depth) {
    if (!key || depth>48 || [visited containsObject:key]) return NO;
    [visited addObject:key];
    NSDictionary *node=PDict(objects[key]); if (!node) return NO;
    NSString *kind=PString(node[@"isa"]);
    NSURL *url=XcodePath(node,parent,base);
    if ([kind isEqualToString:@"PBXGroup"] || [kind isEqualToString:@"PBXVariantGroup"] || [kind isEqualToString:@"XCVersionGroup"]) {
        if (!url) return YES; // e.g. Products or external framework group
        for (id child in PArray(node[@"children"]))
            if (!MapXcodeGroup(PString(child),url,base,objects,paths,visited,depth+1)) return NO;
    } else if (url && ([kind isEqualToString:@"PBXFileReference"] || [kind isEqualToString:@"PBXFileSystemSynchronizedRootGroup"])) {
        paths[key]=url;
    }
    return YES;
}
static BOOL AddXcodeSource(NSURL *file, NSURL *base, NSMutableDictionary *sources, NSMutableDictionary *origins, NSString **reason, BOOL swift) {
    NSString *name=file.lastPathComponent;
    NSString *real=RealPath(file.path), *root=RealPath(base.path);
    NSNumber *regular=nil,*size=nil;
    [file getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nullptr];
    [file getResourceValue:&size forKey:NSURLFileSizeKey error:nullptr];
    if (!(ProjectFileNameValid(name) || (swift && name.length<=100 && [name rangeOfString:@"^[A-Za-z_][A-Za-z0-9_+-]*[.]swift$" options:NSRegularExpressionSearch].location!=NSNotFound)) || !real || !root || !Inside(real,root) || !regular.boolValue || !size)
        return Fail(reason,[@"Missing or unsupported source: " stringByAppendingString:name ?: @"?"]);
    NSString *old=origins[name.lowercaseString];
    if (old) return [old isEqualToString:real] ? YES : Fail(reason,[@"Duplicate filename after flattening: " stringByAppendingString:name]);
    NSString *source=[NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nullptr];
    if (!source) return Fail(reason,[@"Source must be UTF-8: " stringByAppendingString:name]);
    origins[name.lowercaseString]=real; sources[name]=source;
    return YES;
}
// Only emit identifiers and numeric components. Never splice catalog text into Swift.
static NSString *CatalogColor(NSDictionary *color){
    NSDictionary *components=PDict(color[@"components"]);
    NSString *space=PString(color[@"color-space"]);
    if(!components || !([space isEqual:@"srgb"] || [space isEqual:@"display-p3"]))return nil;
    NSMutableArray *values=[NSMutableArray array];
    for(NSString *key in @[@"red",@"green",@"blue",@"alpha"]){
        id raw=components[key] ?: ([key isEqual:@"alpha"]?@"1":nil);
        NSString *v=[raw isKindOfClass:NSNumber.class]?[raw stringValue]:PString(raw);
        if(!v.length || v.length>24)return nil;
        double x;
        if([v rangeOfString:@"^[0][xX][0-9A-Fa-f]{2}$" options:NSRegularExpressionSearch].location!=NSNotFound)
            x=strtol(v.UTF8String,nullptr,16)/255.0;
        else if([v rangeOfString:@"^[0-9]+([.][0-9]+)?$" options:NSRegularExpressionSearch].location!=NSNotFound)x=v.doubleValue;
        else return nil;
        if(x<0 || x>1)return nil;
        [values addObject:@(x).stringValue];
    }
    return [NSString stringWithFormat:@"Color(%@, red: %@, green: %@, blue: %@, opacity: %@)",[space isEqual:@"display-p3"]?@".displayP3":@".sRGB",values[0],values[1],values[2],values[3]];
}
static NSString *CatalogName(NSURL *set){
    NSString *name=set.lastPathComponent.stringByDeletingPathExtension;
    for(NSURL *dir=set.URLByDeletingLastPathComponent;dir.path.length>1 && ![dir.pathExtension isEqual:@"xcassets"];dir=dir.URLByDeletingLastPathComponent){
        NSData *bytes=[NSData dataWithContentsOfURL:[dir URLByAppendingPathComponent:@"Contents.json"]];
        NSDictionary *doc=bytes?PDict([NSJSONSerialization JSONObjectWithData:bytes options:0 error:nullptr]):nil;
        id flag=PDict(doc[@"properties"])[@"provides-namespace"];
        if([flag isEqual:@YES])name=[dir.lastPathComponent stringByAppendingPathComponent:name];
    }
    return name;
}
static BOOL AddCatalogColors(NSURL *base,NSMutableDictionary *sources,NSString **reason,NSMutableDictionary *settings=nil){
    NSMutableDictionary *aliases=[NSMutableDictionary dictionary];
    NSMutableDictionary *colors=[NSMutableDictionary dictionary];
    NSDirectoryEnumerator *files=[NSFileManager.defaultManager enumeratorAtURL:base includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil];
    for(NSURL *folder in files){
        if(![folder.pathExtension isEqual:@"colorset"] || ![folder.path containsString:@".xcassets/"])continue;
        [files skipDescendants];
        NSString *literal=CatalogName(folder);
        if([literal rangeOfString:@"^[A-Za-z][A-Za-z0-9_ /-]{0,159}$" options:NSRegularExpressionSearch].location==NSNotFound)continue;
        NSMutableString *name=[NSMutableString string];
        for(NSString *word in [literal componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" /-"]]){
            if(!word.length)continue;
            NSString *first=[word substringToIndex:1];
            [name appendString:name.length?first.uppercaseString:first.lowercaseString];
            [name appendString:[word substringFromIndex:1]];
        }
        NSURL *json=[folder URLByAppendingPathComponent:@"Contents.json"];
        NSNumber *size=nil;
        if(![json getResourceValue:&size forKey:NSURLFileSizeKey error:nullptr])continue;
        NSData *data=[NSData dataWithContentsOfURL:json];
        NSDictionary *doc=data?PDict([NSJSONSerialization JSONObjectWithData:data options:0 error:nullptr]):nil;
        NSString *light=nil,*dark=nil;
        for(id item in PArray(doc[@"colors"])){
            NSDictionary *variant=PDict(item);
            NSString *value=CatalogColor(PDict(variant[@"color"]));
            if(!value)continue;
            NSArray *traits=PArray(variant[@"appearances"]);
            if(!traits.count)light=value;
            else if(traits.count==1 && [PDict(traits.firstObject)[@"appearance"] isEqual:@"luminosity"] && [PDict(traits.firstObject)[@"value"] isEqual:@"dark"])dark=value;
        }
        if(!light)continue;
        NSString *expr=dark?[NSString stringWithFormat:@"Color(uiColor: UIColor { traits in traits.userInterfaceStyle == .dark ? UIColor(%@) : UIColor(%@) })",dark,light]:light;
        if(colors[name] && ![colors[name] isEqual:expr])return Fail(reason,@"Conflicting catalog colors.");
        colors[name]=expr;aliases[literal]=name;
    }
    if(!colors.count)return YES;
    NSString *file=@"IPMLXDCatalogColors.swift";
    for(NSString *key in sources)if([key caseInsensitiveCompare:file]==NSOrderedSame)return Fail(reason,@"Reserved catalog filename.");
    NSMutableString *code=[NSMutableString stringWithString:@"import SwiftUI\nimport UIKit\nextension ShapeStyle where Self == Color {\n"];
    for(NSString *key in [colors.allKeys sortedArrayUsingSelector:@selector(compare:)])
        [code appendFormat:@"    static var `%@`: Color { %@ }\n",key,colors[key]];
    [code appendString:@"}\n"];
    if(settings)settings[@"catalogColorNames"]=aliases;
    sources[file]=code;
    return YES;
}
static NSDictionary *PMReadTree(NSArray<NSURL *> *,NSString **,NSURL *stage=nil);
static NSDictionary *XcodeDependencies(NSURL *package,NSDictionary *objects,NSDictionary *target,NSMutableOrderedSet *notes){
    NSMutableArray *needs=[NSMutableArray array],*products=[NSMutableArray array];
    NSMutableSet *seen=[NSMutableSet set];
    NSMutableDictionary *identities=[NSMutableDictionary dictionary];
    NSMutableArray *locals=[NSMutableArray array];
    for(NSString *ref in objects)if([PDict(objects[ref])[@"isa"] isEqual:@"XCLocalSwiftPackageReference"])[locals addObject:ref];
    NSMutableDictionary *plan=[@{@"needs":needs,@"products":products} mutableCopy];
    NSArray *groups=@[@"modules",@"assets",@"extras",@"remote"];
    for(NSString *key in groups)plan[key]=[NSMutableDictionary dictionary];
    for(id identifier in PArray(target[@"packageProductDependencies"])){
        NSDictionary *product=PDict(objects[PString(identifier) ?: @""]);
        NSString *key=PString(product[@"package"]),*name=PString(product[@"productName"]);
        if(!name.length)continue;
        if(!key && locals.count==1)key=locals.firstObject;
        NSDictionary *ref=PDict(objects[key ?: @""]);
        if(!ref){[notes addObject:[@"Unresolved package: " stringByAppendingString:name]];continue;}
        if([seen containsObject:key]){
            if(identities[key])[products addObject:[NSString stringWithFormat:@"%@:%@",identities[key],name]];
            continue;
        }
        [seen addObject:key];
        NSString *path=PString(ref[@"relativePath"]);
        if(path && SafePath(path)){
            NSURL *dir=[package.URLByDeletingLastPathComponent URLByAppendingPathComponent:path];
            NSMutableArray *manifests=[NSMutableArray array];
            for(NSURL *file in [NSFileManager.defaultManager enumeratorAtURL:dir includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil])
                if([file.lastPathComponent isEqual:@"Package.swift"])[manifests addObject:file];
            NSString *why=nil;
            NSDictionary *local=PMReadTree(manifests,&why);
            if(!local){[notes addObject:why ?: name];continue;}
            for(NSString *module in local[@"modules"])if(plan[@"modules"][module]){
                [notes addObject:[@"Duplicate local module: " stringByAppendingString:module]];return nil;
            }
            for(NSString *group in groups)[plan[group] addEntriesFromDictionary:local[group]];
            [needs addObjectsFromArray:local[@"needs"]];
            continue;
        }
        NSDictionary *spec=PDict(ref[@"requirement"]);
        NSString *url=PString(ref[@"repositoryURL"]),*kind=PString(spec[@"kind"]);
        NSString *rule=@{@"upToNextMajorVersion":@"from",@"upToNextMinorVersion":@"minor",@"exactVersion":@"exact",@"branch":@"branch",@"revision":@"revision",@"versionRange":@"open"}[kind ?: @""];
        NSString *value=PString(spec[@"minimumVersion"]) ?: PString(spec[@"version"]) ?: PString(spec[@"branch"]) ?: PString(spec[@"revision"]);
        if([rule isEqual:@"open"] && value)value=[value stringByAppendingFormat:@":%@",PString(spec[@"maximumVersion"]) ?: @""];
        BOOL gitlab=[url hasPrefix:@"https://gitlab.com/"];
        if(!rule || !value.length || (!gitlab && ![url hasPrefix:@"https://github.com/"])){
            [notes addObject:[@"Unsupported package reference: " stringByAppendingString:name]];continue;
        }
        NSString *repo=[url substringFromIndex:(gitlab?@"https://gitlab.com/":@"https://github.com/").length];
        if([repo hasSuffix:@"/"])repo=[repo substringToIndex:repo.length-1];
        if([repo hasSuffix:@".git"])repo=[repo substringToIndex:repo.length-4];
        if(!SafePath(repo) || ![repo containsString:@"/"] || [repo rangeOfString:@"[^a-zA-Z0-9_/.-]" options:NSRegularExpressionSearch].location!=NSNotFound){
            [notes addObject:[@"Invalid repository: " stringByAppendingString:name]];continue;
        }
        repo=gitlab?[@"gitlab.com:" stringByAppendingString:repo]:repo.lowercaseString;
        localpm::Requirement requirement{repo.UTF8String,rule.UTF8String,value.UTF8String};
        if(!requirement.valid()){[notes addObject:[@"Invalid requirement: " stringByAppendingString:name]];continue;}
        identities[key]=repo.lastPathComponent.lowercaseString;
        [needs addObject:@[repo,rule,value]];
        [products addObject:[NSString stringWithFormat:@"%@:%@",repo.lastPathComponent.lowercaseString,name]];
    }
    if(!needs.count && ![plan[@"modules"] count])return nil;
    for(NSURL *pin in @[[package URLByAppendingPathComponent:@"project.xcworkspace/xcshareddata/swiftpm/Package.resolved"],[package.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"Package.resolved"]]){
        NSData *data=[NSData dataWithContentsOfURL:pin];
        if(data.length && data.length<=1024*1024){plan[@"lock"]=data;break;}
    }
    return plan;
}
#include "StoryboardSource.h"
#include "VectorAssets.h"
#include "SceneBootstrap.h"
static BOOL XcodeResourceFiles(NSArray<NSURL *> *roots,NSMutableDictionary *settings,NSMutableOrderedSet *notes,NSString **reason,NSMutableDictionary *swiftSources){
    NSMutableDictionary *boards=[NSMutableDictionary dictionary];
    NSFileManager *fm=NSFileManager.defaultManager;
    NSMutableDictionary *files=[NSMutableDictionary dictionary];
    NSMutableSet *visited=[NSMutableSet set];

    for(NSURL *requested in roots){
        NSURL *root=requested;
        if([root.pathExtension isEqual:@"storyboard"]){
            NSURL *compiled=[NSURL fileURLWithPath:[root.path stringByAppendingString:@"c"] isDirectory:YES];
            if(![fm fileExistsAtPath:compiled.path]){
                NSString *name=root.lastPathComponent.stringByDeletingPathExtension;
                NSString *why=@"requires a Swift target";
                NSString *code=swiftSources?IBConvert(root,&why):nil;
                if(code){
                    if(!boards[name] || [root.URLByDeletingLastPathComponent.lastPathComponent isEqual:@"Base.lproj"])boards[name]=code;
                    [notes addObject:[NSString stringWithFormat:@"UIKit XML → Swift: %@ (explicit UIStoryboard calls)",name]];
                }else [notes addObject:[NSString stringWithFormat:@"Storyboard %@ skipped: %@",name,why]];
                continue;
            }
            root=compiled;
        }
        if([root.pathExtension isEqual:@"storyboardc"]){
            NSString *prefix=root.lastPathComponent;
            NSString *locale=root.URLByDeletingLastPathComponent.lastPathComponent;
            if([locale.pathExtension isEqual:@"lproj"])prefix=[locale stringByAppendingPathComponent:prefix];
            NSString *info=[prefix stringByAppendingPathComponent:@"Info.plist"];
            if(files[info])continue;
            NSArray *paths=[fm subpathsOfDirectoryAtPath:root.path error:nullptr];
            if(![paths containsObject:@"Info.plist"])return Fail(reason, [@"Missing storyboard metadata: " stringByAppendingString:prefix]);
            for(NSString *relative in paths){
                NSString *key=[prefix stringByAppendingPathComponent:relative];
                NSString *path=[root.path stringByAppendingPathComponent:relative];
                BOOL directory=NO;
                if(![fm fileExistsAtPath:path isDirectory:&directory] || directory)continue;
                if(!CompiledInterfacePath(key))return Fail(reason,[@"Unsupported storyboard file: " stringByAppendingString:key]);
                NSData *bytes=[NSData dataWithContentsOfFile:path];
                if(!bytes)return Fail(reason,@"Cannot read storyboard");
                files[key]=[bytes base64EncodedStringWithOptions:0];
            }
            continue;
        }
        if([root.pathExtension isEqual:@"xcassets"]){
            NSURL *car=[root.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"Assets.car"];
            if([fm fileExistsAtPath:car.path])root=car;
        }
        NSNumber *dir=nil;
        if(![root getResourceValue:&dir forKey:NSURLIsDirectoryKey error:nullptr])continue;
        id list=dir.boolValue?(id)[fm enumeratorAtURL:root includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil]:(id)@[root];
        for(NSURL *file in list){
            if([visited containsObject:file.path])continue;
            [visited addObject:file.path];
            NSURL *parent=file.URLByDeletingLastPathComponent;
            NSString *key=file.lastPathComponent;
            if([file.path containsString:@".xcassets/"]){
                BOOL symbol=[parent.pathExtension isEqual:@"symbolset"];
                if((!symbol && ![parent.pathExtension isEqual:@"imageset"]) || ![key isEqual:@"Contents.json"])continue;
                NSData *bytes=[NSData dataWithContentsOfURL:file];
                if(!bytes.length)continue;
                NSDictionary *doc=PDict([NSJSONSerialization JSONObjectWithData:bytes options:0 error:nullptr]);
                NSArray *renditions=PArray(doc[symbol?@"symbols":@"images"]);
                NSMutableSet *emitted=[NSMutableSet set];
                // Prefer explicit iPhone renditions, then universal fallbacks.
                for(NSString *idiom in @[@"iphone",@"universal"])for(id raw in renditions) @autoreleasepool {
                    NSDictionary *image=PDict(raw);
                    NSString *filename=PString(image[@"filename"]),*scale=PString(image[@"scale"]);
                    NSString *ext=filename.pathExtension.lowercaseString;
                    if(!filename.length || ![filename isEqual:filename.lastPathComponent] || !SafePath(filename) ||
                       ![image[@"idiom"] isEqual:idiom] || PArray(image[@"appearances"]).count ||
                       (scale && ![@[@"1x",@"2x",@"3x"] containsObject:scale]))continue;
                    BOOL vector=[ext isEqual:@"pdf"] || [ext isEqual:@"svg"];
                    if(!vector && ![@[@"png",@"jpg",@"jpeg"] containsObject:ext])continue;
                    NSData *body=[NSData dataWithContentsOfURL:[parent URLByAppendingPathComponent:filename]];
                    if(!body)return Fail(reason,@"Cannot read catalog image.");
                    int first=scale?scale.intValue:1,last=(!scale && vector)?3:first;
                    for(int density=first;density<=last;density++) @autoreleasepool {
                        if([emitted containsObject:@(density)])continue;
                        NSString *suffix=density==1?@"":[NSString stringWithFormat:@"@%dx",density];
                        NSString *name=[NSString stringWithFormat:@"%@%@.%@",CatalogName(parent),suffix,vector?@"png":ext];
                        if(!XcodeAssetPath(name))continue;
                        NSData *payload=vector?IPMVectorPNG(body,[ext isEqual:@"pdf"],symbol,density):body;
                        if(!payload){[notes addObject:[@"Unsupported vector: " stringByAppendingString:filename]];continue;}
                        NSString *encoded=[payload base64EncodedStringWithOptions:0];
                        if(files[name] && ![files[name] isEqual:encoded])return Fail(reason,@"Duplicate catalog image.");
                        files[name]=encoded;
                        [emitted addObject:@(density)];
                    }
                }
                continue;
            }
            if([parent.pathExtension isEqual:@"lproj"])key=[parent.lastPathComponent stringByAppendingPathComponent:key];
            if(!XcodeAssetPath(key) || [key isEqual:@"project.json"])continue;
            NSNumber *regular=nil;
            if(![file getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nullptr] || !regular.boolValue)continue;
            NSData *body=[NSData dataWithContentsOfURL:file];
            if(!body)return Fail(reason,@"Cannot read app resource.");
            if(files[key])return Fail(reason,[@"Duplicate app resource: " stringByAppendingString:key]);
            files[key]=[body base64EncodedStringWithOptions:0];
        }
    }
    if(boards.count){
        if(swiftSources[@"IPMStoryboard.swift"])return Fail(reason,@"Reserved file IPMStoryboard.swift");
        NSMutableString *swift=[NSMutableString stringWithString:@"import UIKit\n@MainActor final class IPMStoryboard {\nlet name: String\ninit(name: String, bundle: Bundle? = nil) { self.name = name }\nfunc instantiateInitialViewController() -> UIViewController? { make(nil) }\nfunc instantiateViewController(withIdentifier id: String) -> UIViewController { guard let vc = make(id) else { fatalError(\"Unknown scene\") }; return vc }\nprivate func make(_ identifier: String?, scene: String? = nil, visited: Set<String> = []) -> UIViewController? {\n"];
        NSArray *names=[boards.allKeys sortedArrayUsingSelector:@selector(compare:)];
        for(NSString *name in names)[swift appendFormat:@"if name == %@ {\n%@}\n",IBText(name),boards[name]];
        [swift appendString:@"return nil\n}\n}\n"];
        if([swift containsString:@"IPMTable("] || [swift containsString:@"IPMGrid("])[swift appendString:IBCellRuntime()];
        swiftSources[@"IPMStoryboard.swift"]=swift;
        settings[@"convertedStoryboards"]=names;
    }
    if(files.count){
        settings[@"xcodeAssets"]=files;
        if(!XcodeAssetsValid(settings))return Fail(reason,@"Conflicting app resources.");
        [notes addObject:[NSString stringWithFormat:@"Imported %lu app resources.",(unsigned long)files.count]];
    }
    return YES;
}
// Keep the private extraction alive only until the picker is dismissed or read.
@interface IPMImportStage : NSObject
@property(nonatomic,strong) NSURL *directory;
@end
@implementation IPMImportStage
- (void)dealloc {if(_directory)[NSFileManager.defaultManager removeItemAtURL:_directory error:nullptr];}
@end

static NSDictionary *XcodeConfiguration(NSDictionary *objects,NSDictionary *owner,NSString *requested){
    NSDictionary *list=PDict(objects[PString(owner[@"buildConfigurationList"]) ?: @""]);
    NSString *wanted=requested ?: PString(list[@"defaultConfigurationName"]) ?: @"Release";
    NSDictionary *first=nil;
    for(id item in PArray(list[@"buildConfigurations"])){
        NSDictionary *config=PDict(objects[PString(item) ?: @""]);
        if(!first)first=config;
        if([config[@"name"] isEqual:wanted])return config;
    }
    return first;
}
static BOOL IPhoneTarget(NSDictionary *objects,NSDictionary *root,NSDictionary *target){
    NSMutableDictionary *settings=[NSMutableDictionary dictionary];
    for(NSDictionary *owner in @[root,target]){
        NSDictionary *values=PDict(XcodeConfiguration(objects,owner,nil)[@"buildSettings"]);
        if(values)[settings addEntriesFromDictionary:values];
    }
    NSString *sdk=PString(settings[@"SDKROOT"]),*platforms=PString(settings[@"SUPPORTED_PLATFORMS"]);
    if(platforms.length && ![platforms containsString:@"$("])return [platforms containsString:@"iphoneos"];
    return !sdk.length || [sdk hasPrefix:@"iphoneos"] || [sdk hasPrefix:@"$("] || [sdk isEqual:@"auto"];
}
static NSDictionary *ReadXcodeProject(NSURL *pbx, NSString **reason,BOOL swift,NSString *selectedID=nil,IPMImportStage *stage=nil) {
    NSURL *package=pbx.URLByDeletingLastPathComponent, *base=package.URLByDeletingLastPathComponent;
    NSData *data=[NSData dataWithContentsOfURL:pbx];
    id raw=data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nullptr error:nullptr] : nil;
    NSDictionary *doc=PDict(raw), *objects=PDict(doc[@"objects"]);
    NSString *rootID=PString(doc[@"rootObject"]);
    NSDictionary *root=rootID ? PDict(objects[rootID]) : nil;
    if (!root || !objects || !objects.count) { Fail(reason,@"Cannot read project.pbxproj."); return nil; }
    NSMutableArray *targets=[NSMutableArray array];
    for(id t in PArray(root[@"targets"])){
        NSString *key=PString(t);
        NSDictionary *target=key?PDict(objects[key]):nil;
        if(![target[@"productType"] isEqual:@"com.apple.product-type.application"] || !IPhoneTarget(objects,root,target))continue;
        if(!selectedID || [key isEqual:selectedID])[targets addObject:key];
    }
    if(!targets.count){Fail(reason,@"В проекте нет доступной цели приложения iOS.");return nil;}
    if(targets.count>1){
        if(!stage){Fail(reason,@"Выберите цель приложения iOS.");return nil;}
        NSMutableArray *choices=[NSMutableArray array];
        for(NSString *key in targets){
            NSString *title=PString(objects[key][@"name"]) ?: key;
            NSDictionary *(^load)(void)=^NSDictionary *{
                NSString *failure=nil;
                NSDictionary *value=ReadXcodeProject(pbx,&failure,YES,key,stage);
                BOOL isSwift=value!=nil;
                if(!value && [failure isEqual:@"The application target has no Swift files."])
                    value=ReadXcodeProject(pbx,&failure,NO,key,stage);
                return value?@{@"project":value,@"swift":@(isSwift)}:@{@"error":failure ?: @"Import failed"};
            };
            [choices addObject:@{@"name":title,@"load":[load copy]}];
        }
        [choices sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [a[@"name"] localizedStandardCompare:b[@"name"]];}];
        return @{@"targetChoices":choices};
    }
    NSDictionary *target=objects[targets.firstObject];
    NSMutableDictionary *paths=[NSMutableDictionary dictionary];
    if (!MapXcodeGroup(PString(root[@"mainGroup"]),base,base,objects,paths,[NSMutableSet set],0)) { Fail(reason,@"Unsupported Xcode group structure."); return nil; }
    NSMutableDictionary *sources=[NSMutableDictionary dictionary], *origins=[NSMutableDictionary dictionary];
    NSMutableOrderedSet *notes=[NSMutableOrderedSet orderedSet];
    [notes addObject:@"Imports sources and supported resources. Signing and Xcode scripts are excluded."];
    NSDictionary *plan=swift?XcodeDependencies(package,objects,target,notes):nil;
    if (PArray(target[@"dependencies"]).count || (!swift && PArray(target[@"packageProductDependencies"]).count))
        [notes addObject:@"Target dependencies / Swift packages must be configured separately."];
    NSMutableArray *resourceRoots=[NSMutableArray array];
    for (id phaseID in PArray(target[@"buildPhases"])) {
        NSString *key=PString(phaseID); NSDictionary *phase=key ? PDict(objects[key]) : nil;
        if([phase[@"isa"] isEqual:@"PBXResourcesBuildPhase"]){
            for(id item in PArray(phase[@"files"])){
                NSDictionary *build=PDict(objects[PString(item) ?: @""]);
                NSString *ref=PString(build[@"fileRef"]) ?: @"";
                if(paths[ref])[resourceRoots addObject:paths[ref]];
                else if(![PDict(objects[ref])[@"isa"] isEqual:@"PBXVariantGroup"])[notes addObject:[@"Unresolved resource: " stringByAppendingString:ref]];
                NSDictionary *group=PDict(objects[ref]);
                if([group[@"isa"] isEqual:@"PBXVariantGroup"])
                    for(id child in PArray(group[@"children"]))if(PString(child) && paths[child])[resourceRoots addObject:paths[child]];
            }
            continue;
        }
        if (![phase[@"isa"] isEqual:@"PBXSourcesBuildPhase"]) {
            if ([phase[@"isa"] isEqual:@"PBXShellScriptBuildPhase"] || PArray(phase[@"files"]).count)
                [notes addObject:@"Non-source build phases were not imported."];
            continue;
        }
        for (id buildID in PArray(phase[@"files"])) {
            NSString *bk=PString(buildID); NSDictionary *build=bk ? PDict(objects[bk]) : nil;
            NSString *ref=PString(build[@"fileRef"]);
            NSURL *url=ref ? paths[ref] : nil;
            if (!url || ![(swift?@[@"m",@"mm",@"swift"]:@[@"m",@"mm"]) containsObject:url.pathExtension]) {
                Fail(reason,@"Target contains unsupported or unresolved sources. Only Objective-C .m and Objective-C++ .mm are supported; Swift and standalone C/C++ targets are not imported."); return nil;
            }
            if (!AddXcodeSource(url,base,sources,origins,reason,swift)) return nil;
            if (PDict(build[@"settings"]).count) [notes addObject:@"Per-file compiler flags were not imported."];
        }
    }
    // Recent Xcode projects use synchronized filesystem groups instead of
    // explicit build-file references. Support uncomplicated groups only.
    for (id groupID in PArray(target[@"fileSystemSynchronizedGroups"])) {
        NSString *key=PString(groupID); NSDictionary *group=key ? PDict(objects[key]) : nil;
        NSURL *folder=key ? paths[key] : nil;
        if (!folder || PArray(group[@"exceptions"]).count || PArray(group[@"explicitFolders"]).count || PDict(group[@"explicitFileTypes"]).count) {
            Fail(reason,@"Synchronized group has custom membership or file-type rules. Convert it to a regular group in Xcode first."); return nil;
        }
        NSDirectoryEnumerator *en=[NSFileManager.defaultManager enumeratorAtURL:folder includingPropertiesForKeys:@[NSURLIsRegularFileKey] options:NSDirectoryEnumerationSkipsHiddenFiles|NSDirectoryEnumerationSkipsPackageDescendants errorHandler:^BOOL(NSURL *u,NSError *e){return NO;}];
        if (!en) { Fail(reason,@"Cannot read synchronized group."); return nil; }
        [resourceRoots addObject:folder];
        for (NSURL *file in en) {
            NSNumber *regular=nil; [file getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nullptr];
            if (!regular.boolValue) continue;
            NSString *ext=file.pathExtension.lowercaseString;
            if ([(swift?@[@"m",@"mm",@"h",@"hpp",@"swift"]:@[@"m",@"mm",@"h",@"hpp"]) containsObject:ext]) {
                if (!AddXcodeSource(file,base,sources,origins,reason,swift)) return nil;
            } else if ([@[@"swift",@"c",@"cc",@"cpp",@"cxx",@"s",@"metal"] containsObject:ext]) {
                Fail(reason,@"Synchronized target contains an unsupported source language."); return nil;
            }
        }
    }
    // Headers are not listed in PBXSourcesBuildPhase. Bring local header refs
    // along, but never import arbitrary external source or execute any scripts.
    for (NSString *key in paths) {
        NSURL *file=paths[key];
        if ([@[@"h",@"hpp"] containsObject:file.pathExtension] && !AddXcodeSource(file,base,sources,origins,reason,swift)) return nil;
    }
    BOOL hasSwift=NO;for(NSString *name in sources)if([name.pathExtension isEqual:@"swift"])hasSwift=YES;
    if ((!swift && !sources[@"main.m"]) || (swift && !hasSwift)) { Fail(reason,swift?@"The application target has no Swift files.":@"A target main.m is required by ipmlxd."); return nil; }
    [notes addObject:@"Folders are flattened; update path-based #import directives if necessary."];
    NSMutableDictionary *buildSettings=[NSMutableDictionary dictionary];
    for (NSDictionary *owner in @[root,target]) {
        NSDictionary *selected=XcodeConfiguration(objects,owner,nil);
        if (PDict(selected[@"buildSettings"])) [buildSettings addEntriesFromDictionary:selected[@"buildSettings"]];
        if (selected[@"baseConfigurationReference"]) [notes addObject:@".xcconfig settings were not expanded."];
    }
    NSMutableDictionary *settings=[DefaultProjectSettings() mutableCopy];
    NSString *product=PString(target[@"name"]) ?: package.lastPathComponent.stringByDeletingPathExtension;
    NSDictionary *info=nil;
    NSString *infoPath=PString(buildSettings[@"INFOPLIST_FILE"]);
    if (infoPath.length) {
        infoPath=[infoPath stringByReplacingOccurrencesOfString:@"$(SRCROOT)/" withString:@""];
        infoPath=[infoPath stringByReplacingOccurrencesOfString:@"$(PROJECT_DIR)/" withString:@""];
        NSURL *infoURL=XcodePath(@{@"path":infoPath,@"sourceTree":@"SOURCE_ROOT"},base,base);
        NSData *body=infoURL ? [NSData dataWithContentsOfURL:infoURL] : nil;
        if (body) info=PDict([NSPropertyListSerialization propertyListWithData:body options:NSPropertyListImmutable format:nullptr error:nullptr]);
        if (info) [notes addObject:@"Custom Info.plist keys are not reproduced (only basic app metadata is transferred)."];
    }
    NSString *display=PString(buildSettings[@"INFOPLIST_KEY_CFBundleDisplayName"]) ?: PString(info[@"CFBundleDisplayName"]) ?: PString(buildSettings[@"PRODUCT_NAME"]) ?: product;
    display=[display stringByReplacingOccurrencesOfString:@"$(TARGET_NAME)" withString:product];
    display=[display stringByReplacingOccurrencesOfString:@"$(PRODUCT_NAME)" withString:product];
    if (display.length && display.length<=120 && ![display containsString:@"$("]) settings[@"name"]=display;
    NSDictionary *keys=@{@"identifier":@"PRODUCT_BUNDLE_IDENTIFIER",@"version":@"MARKETING_VERSION",@"build":@"CURRENT_PROJECT_VERSION"};
    NSDictionary *plistKeys=@{@"identifier":@"CFBundleIdentifier",@"version":@"CFBundleShortVersionString",@"build":@"CFBundleVersion"};
    for (NSString *key in keys) {
        NSString *value=PString(buildSettings[keys[key]]) ?: PString(info[plistKeys[key]]);
        if (value.length) {
            NSMutableDictionary *candidate=[settings mutableCopy]; candidate[key]=value;
            if (ProjectSettingsValid(candidate)) settings=candidate;
            else [notes addObject:[NSString stringWithFormat:@"Unresolved %@; ipmlxd default used.",keys[key]]];
        }
    }
    if(swift){
        for(NSString *configuration in @[@"Debug",@"Release"]){
            NSMutableOrderedSet *symbols=[NSMutableOrderedSet orderedSet];
            for(NSDictionary *owner in @[root,target]){
                NSDictionary *config=XcodeConfiguration(objects,owner,configuration);
                id flags=PDict(config[@"buildSettings"])[@"SWIFT_ACTIVE_COMPILATION_CONDITIONS"];
                NSArray *parts=PString(flags)?[flags componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]:PArray(flags);
                for(id part in parts)if(PString(part) && [part length]<=100 && [part rangeOfString:@"^[A-Za-z_][A-Za-z0-9_]*$" options:NSRegularExpressionSearch].location!=NSNotFound)[symbols addObject:part];
            }
            if(symbols.count)settings[[@"xcodeFlags" stringByAppendingString:configuration]]=symbols.array;
        }
        if(!AddCatalogColors(base,sources,reason,settings))return nil;
        NSString *bridge=PString(buildSettings[@"SWIFT_OBJC_BRIDGING_HEADER"]);
        if(bridge.length){
            NSString *name=bridge.lastPathComponent;
            if(!sources[name] || (sources[@"Bridging.h"] && ![name isEqual:@"Bridging.h"])){Fail(reason,@"Bridging header could not be mapped.");return nil;}
            sources[@"Bridging.h"]=sources[name];
        }
        if(!sources[@"App.swift"]){for(NSString *name in sources)if([name caseInsensitiveCompare:@"App.swift"]==NSOrderedSame){Fail(reason,@"Rename app.swift to App.swift.");return nil;}sources[@"App.swift"]=@"// Imported Swift application\n";}
        NSString *language=PString(buildSettings[@"SWIFT_VERSION"]);if([language hasPrefix:@"5"])settings[@"language"]=@"5";else if([language hasPrefix:@"6"])settings[@"language"]=@"6";
        settings[@"ipa"]=@YES;
        NSString *optimization=PString(buildSettings[@"SWIFT_OPTIMIZATION_LEVEL"]);if([optimization isEqual:@"-Onone"])settings[@"configuration"]=@"Debug";else if([optimization hasPrefix:@"-O"])settings[@"configuration"]=@"Release";
    }
    // Synchronized groups may list the parent directory rather than each storyboard.
    for(NSURL *folder in [resourceRoots copy]){
        NSNumber *directory=nil;
        if(folder.pathExtension.length || ![folder getResourceValue:&directory forKey:NSURLIsDirectoryKey error:nullptr] || !directory.boolValue)continue;
        for(NSURL *resource in [NSFileManager.defaultManager enumeratorAtURL:folder includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil])
            if([resource.pathExtension isEqual:@"storyboard"] && ![resourceRoots containsObject:resource])[resourceRoots addObject:resource];
    }
    if(!XcodeResourceFiles(resourceRoots,settings,notes,reason,swift?sources:nil))return nil;
    if(swift && settings[@"convertedStoryboards"]){
        NSDictionary *manifest=PDict(info[@"UIApplicationSceneManifest"]);
        NSArray *configs=PArray(PDict(manifest[@"UISceneConfigurations"])[@"UIWindowSceneSessionRoleApplication"]);
        NSDictionary *config=PDict(configs.firstObject);
        NSString *board=PString(config[@"UISceneStoryboardFile"]) ?: PString(buildSettings[@"INFOPLIST_KEY_UIMainStoryboardFile"]) ?: PString(info[@"UIMainStoryboardFile"]);
        if([settings[@"convertedStoryboards"] containsObject:board ?: @""]){
            NSString *source=sources[@"SceneDelegate.swift"];
            if(source && IPMConnectScene(source,board)!=source){
                settings[@"ipmSceneBoard"]=board;
                settings[@"ipmSceneName"]=PString(config[@"UISceneConfigurationName"]) ?: @"Default Configuration";
                [notes addObject:[NSString stringWithFormat:@"SceneDelegate → %@",board]];
            }else [notes addObject:[NSString stringWithFormat:@"Use UIStoryboard(name: \"%@\", bundle: nil) to open the converted scene.",board]];
        }
    }
    for(NSString *field in @[@"UIMainStoryboardFile",@"UILaunchStoryboardName"]){
        NSString *name=PString(buildSettings[[@"INFOPLIST_KEY_" stringByAppendingString:field]]) ?: PString(info[field]);
        if(!name.length || [name rangeOfString:@"^[A-Za-z0-9_ -]+$" options:NSRegularExpressionSearch].location==NSNotFound)continue;
        NSString *path=[name stringByAppendingString:@".storyboardc/Info.plist"];
        if(settings[@"xcodeAssets"][path] || settings[@"xcodeAssets"][[@"Base.lproj/" stringByAppendingString:path]])settings[field]=name;
    }
    NSMutableDictionary *imported=[@{@"sources":sources,@"settings":settings,@"notes":[[notes array] componentsJoinedByString:@"\n"]} mutableCopy];
    if(plan)imported[@"dependencyPlan"]=plan;
    return imported;
}
NSDictionary *ReadXcodeZIP(NSURL *archive, NSString **reason) {
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *stage=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    if (![fm createDirectoryAtURL:stage withIntermediateDirectories:NO attributes:nil error:nullptr]) { Fail(reason,@"Cannot create staging directory."); return nil; }
    NSDictionary *result=nil;
    if (Extract(archive,stage,[NSMutableArray array],reason,YES)) {
        NSMutableArray<NSURL *> *projects=[NSMutableArray array];
        for (NSURL *file in [fm enumeratorAtURL:stage includingPropertiesForKeys:@[NSURLIsRegularFileKey] options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil]) {
            if ([file.lastPathComponent isEqualToString:@"project.pbxproj"] && [file.URLByDeletingLastPathComponent.pathExtension isEqualToString:@"xcodeproj"]) {
                NSNumber *regular=nil; [file getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nullptr];
                if (regular.boolValue) [projects addObject:file];
            }
        }
        if (projects.count==1) result=ReadXcodeProject(projects.firstObject,reason,NO);
        else Fail(reason,@"ZIP must contain exactly one .xcodeproj with project.pbxproj and its source folder.");
    }
    [fm removeItemAtURL:stage error:nullptr];
    return result;
}

BOOL ExtractGeneratedIPA(NSURL *archive,NSURL *stage,NSString **reason) {
    // Bounded, symlink-rejecting extraction of a generated single-app IPA.
    if(!Extract(archive,stage,[NSMutableArray array],reason,YES)) return NO;
    NSFileManager *fm=NSFileManager.defaultManager;
    NSArray *root=[fm contentsOfDirectoryAtPath:stage.path error:nullptr];
    NSURL *payload=[stage URLByAppendingPathComponent:@"Payload" isDirectory:YES];
    NSArray *apps=[fm contentsOfDirectoryAtPath:payload.path error:nullptr];
    if(root.count!=1 || ![root containsObject:@"Payload"] || apps.count!=1 || ![apps containsObject:@"Demo.app"])
        return Fail(reason,@"Expected a single ipmlxd-generated app.");
    return YES;
}

static BOOL StageFolder(NSURL *,NSURL *,NSString **);
NSDictionary *ImportProjectAtURL(NSURL *input,BOOL folder,BOOL *swift,BOOL *xcode,NSString **reason){
    NSFileManager *fm=NSFileManager.defaultManager;
    IPMImportStage *owner=[IPMImportStage new];
    NSURL *stage=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSError *error=nil;
    if(![fm createDirectoryAtURL:stage withIntermediateDirectories:NO attributes:nil error:&error]){
        Fail(reason,error.localizedDescription);return nil;
    }
    owner.directory=stage;
    // Retain the directory during enumeration and in each pending target loader.
    __attribute__((objc_precise_lifetime)) IPMImportStage *lease=owner;
    BOOL ready=folder ? StageFolder(input,stage,reason) : Extract(input,stage,[NSMutableArray array],reason,YES);
    if(!ready)return nil;
    *swift=YES;*xcode=NO;
    NSMutableArray *projects=[NSMutableArray array];
    for(NSURL *file in [fm enumeratorAtURL:stage includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil]){
        if([file.lastPathComponent isEqual:@"project.pbxproj"] && [file.URLByDeletingLastPathComponent.pathExtension.lowercaseString isEqual:@"xcodeproj"])
            [projects addObject:file];
    }
    if(projects.count){
        *xcode=YES;
        if(projects.count!=1){Fail(reason,@"Выберите папку одного проекта .xcodeproj.");return nil;}
        NSString *failure=nil;
        NSDictionary *parsed=ReadXcodeProject(projects.firstObject,&failure,YES,nil,lease);
        if(!parsed && [failure isEqual:@"The application target has no Swift files."]){
            *swift=NO;
            parsed=ReadXcodeProject(projects.firstObject,&failure,NO,nil,lease);
        }
        if(!parsed)Fail(reason,failure ?: @"Cannot read Xcode target.");
        return parsed;
    }
    if([fm fileExistsAtPath:[stage URLByAppendingPathComponent:@"main.m"].path] &&
       [fm fileExistsAtPath:[stage URLByAppendingPathComponent:@"project.json"].path]){
        NSDictionary *flat=ReadFlatProject(stage,nullptr);
        if(flat){*swift=NO;return flat;}
    }
    NSDictionary *result=nil;
    NSMutableDictionary *sources=[NSMutableDictionary dictionary];NSMutableSet *seen=[NSMutableSet set];BOOL valid=YES;
    for(NSURL *file in [fm enumeratorAtURL:stage includingPropertiesForKeys:@[NSURLIsRegularFileKey,NSURLFileSizeKey] options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil]){
        NSString *name=file.lastPathComponent;
        if(![@[@"swift",@"m",@"mm",@"h",@"hpp"] containsObject:file.pathExtension] || [name isEqual:@"Package.swift"])continue;
        NSString *relative=[file.path substringFromIndex:stage.path.length];
        if([relative containsString:@"/Tests/"] || [relative containsString:@"/UITests/"])continue;
        NSNumber *regular=nil,*size=nil;[file getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nullptr];[file getResourceValue:&size forKey:NSURLFileSizeKey error:nullptr];
        if(!regular.boolValue || !size || name.length>100 || [name rangeOfString:@"^[A-Za-z_][A-Za-z0-9_+-]*[.](swift|m|mm|h|hpp)$" options:NSRegularExpressionSearch].location==NSNotFound || [seen containsObject:name.lowercaseString]){valid=NO;break;}
        NSString *body=[NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nullptr];if(!body){valid=NO;break;}
        sources[name]=body;[seen addObject:name.lowercaseString];
    }
    BOOL hasSwift=NO;for(NSString *name in sources)if([name.pathExtension isEqual:@"swift"])hasSwift=YES;
    NSMutableDictionary *catalog=[NSMutableDictionary dictionary];
    if(valid && hasSwift && AddCatalogColors(stage,sources,reason,catalog)){
        if(!sources[@"App.swift"]){if([seen containsObject:@"app.swift"])valid=NO;else sources[@"App.swift"]=@"// Imported Swift sources\n";}
        NSData *raw=[NSData dataWithContentsOfURL:[stage URLByAppendingPathComponent:@"project.json"]];
        id settings=raw?[NSJSONSerialization JSONObjectWithData:raw options:0 error:nullptr]:nil;
        NSMutableDictionary *merged=[(ProjectSettingsValid(settings)?settings:DefaultProjectSettings()) mutableCopy];
        [merged addEntriesFromDictionary:catalog];
        if(valid)result=@{@"sources":sources,@"settings":merged};
    }
    if(!result)Fail(reason,@"Expected Swift source files with unique names.");
    return result;
}

NSDictionary *ReadSwiftSourceZIP(NSURL *archive,NSString **reason){
    BOOL swift=NO,xcode=NO;
    NSDictionary *result=ImportProjectAtURL(archive,NO,&swift,&xcode,reason);
    if(result && !swift){Fail(reason,@"The application target has no Swift files.");return nil;}
    return result;
}

// Accept a single xcframework and never use paths from an unchecked archive.
NSDictionary *ReadBinaryZIP(NSData *zip,NSString *module,NSString **reason){
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *temp=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSURL *file=[temp URLByAppendingPathComponent:@"library.zip"],*stage=[temp URLByAppendingPathComponent:@"content" isDirectory:YES];
    NSDictionary *answer=nil;
    if([fm createDirectoryAtURL:stage withIntermediateDirectories:YES attributes:nil error:nullptr] &&
       [zip writeToURL:file atomically:YES] && Extract(file,stage,[NSMutableArray array],reason,YES)){
        NSURL *match=nil;
        for(NSURL *child in [fm enumeratorAtURL:stage includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil]){
            if(![child.pathExtension isEqual:@"xcframework"])continue;
            if(match){match=nil;break;}
            match=child;
        }
        if(match)answer=PMReadBinary(match,module);
        if(!answer)Fail(reason,@"Expected a single iOS arm64 XCFramework.");
    }
    [fm removeItemAtURL:temp error:nullptr];return answer;
}

static NSDictionary *PMReadManifest(NSURL *manifestURL,BOOL useFolderName){
    NSFileManager *fm=NSFileManager.defaultManager;
    NSDictionary *result=nil;
    NSURL *root=[manifestURL URLByDeletingLastPathComponent],*sourcesRoot=[root URLByAppendingPathComponent:@"Sources" isDirectory:YES];
    NSData *manifest=[NSData dataWithContentsOfURL:manifestURL];
    std::vector<localpm::Target> targets;
    localpm::Reader reader;
    BOOL parsed=manifest && reader.parse(std::string((const char *)manifest.bytes ?: "",manifest.length),targets);
    if(parsed && targets.empty()){
        for(NSURL *child in [fm contentsOfDirectoryAtURL:sourcesRoot includingPropertiesForKeys:@[NSURLIsDirectoryKey] options:NSDirectoryEnumerationSkipsHiddenFiles error:nullptr]){
            NSNumber *directory=nil;[child getResourceValue:&directory forKey:NSURLIsDirectoryKey error:nullptr];
            if(directory.boolValue){
                localpm::Target item;
                item.name=child.lastPathComponent.UTF8String;
                item.path="Sources/"+item.name;
                targets.push_back(item);
            }
        }
    }
    if(parsed && !targets.empty()){
        NSMutableDictionary *modules=[NSMutableDictionary dictionary],*assets=[NSMutableDictionary dictionary],*extras=[NSMutableDictionary dictionary];
        NSMutableDictionary *remote=[NSMutableDictionary dictionary];
        NSMutableSet *moduleNames=[NSMutableSet set];

        for(const auto &target:targets){
            NSString *module=[NSString stringWithUTF8String:target.name.c_str()];
            NSString *path=[NSString stringWithUTF8String:target.path.c_str()];
            if(!module || !path || !localpm::safe(target.path))break;
            NSURL *folder=[root URLByAppendingPathComponent:path isDirectory:YES];
            NSString *prefix=[folder.path stringByAppendingString:@"/"];
            if([moduleNames containsObject:module.lowercaseString])break;
            [moduleNames addObject:module.lowercaseString];
            BOOL ok=module.length<=60 && [module rangeOfString:@"^[A-Za-z_][A-Za-z0-9_]*$" options:NSRegularExpressionSearch].location!=NSNotFound;
            if(!ok)break;
            if(target.options.count("providesProducts")){
                NSMutableArray *names=[NSMutableArray array];
                for(auto &v:target.options.at("providesProducts"))[names addObject:@(v.c_str())];
                extras[module]=@{@"providesProducts":names};
            }
            if(target.binary){
                if(!target.url.empty()){
                    remote[module]=@[@(target.url.c_str()),@(target.checksum.c_str())];modules[module]=@{};continue;
                }
                NSDictionary *slice=PMReadBinary(folder,module);
                if(!slice)break;
                NSMutableDictionary *meta=[slice mutableCopy];
                if(extras[module])[meta addEntriesFromDictionary:extras[module]];
                modules[module]=@{};extras[module]=meta;continue;
            }
            if(!target.options.empty()){
                NSMutableDictionary *options=[NSMutableDictionary dictionary];
                for(auto &option:target.options){
                    NSMutableArray *values=[NSMutableArray array];
                    for(auto &v:option.second){
                        if((option.first=="dependencies" || option.first=="requiredTargets") && reader.macroHosts.count(v))continue;
                        [values addObject:@(v.c_str())];
                    }
                    options[@(option.first.c_str())]=values;
                }
                extras[module]=options;
            }
            if(!target.defines.empty()){
                NSMutableArray *flags=[NSMutableArray array];
                for(const auto &flag:target.defines)[flags addObject:@(flag.c_str())];
                NSMutableDictionary *details=[extras[module] mutableCopy] ?: [NSMutableDictionary dictionary];
                details[@"defines"]=flags;extras[module]=details;
            }
            NSMutableDictionary *native=[NSMutableDictionary dictionary];
            NSMutableDictionary *resources=[NSMutableDictionary dictionary];
            NSMutableDictionary *files=[NSMutableDictionary dictionary];NSMutableSet *seen=[NSMutableSet set];
            for(NSURL *file in [fm enumeratorAtURL:folder includingPropertiesForKeys:@[NSURLIsRegularFileKey,NSURLFileSizeKey] options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil]){
                NSNumber *regular=nil,*size=nil;[file getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nullptr];if(!regular.boolValue)continue;
                if(![file.path hasPrefix:prefix]){ok=NO;break;}
                NSString *relative=[file.path substringFromIndex:prefix.length];
                auto rule=target.resource(relative.UTF8String);
                if(!target.include(relative.UTF8String,!rule && ([file.pathExtension isEqual:@"swift"] || PMUnit(relative))))continue;
                NSString *name=file.lastPathComponent;[file getResourceValue:&size forKey:NSURLFileSizeKey error:nullptr];
                if(!rule && (PMUnit(relative) || PMHeader(relative))){
                    if(!PMNativePath(relative) || !size){ok=NO;break;}
                    NSString *text=[NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nullptr];
                    if(!text){ok=NO;break;}
                    native[relative]=text;continue;
                }
                if(!rule && [file.pathExtension isEqual:@"modulemap"]){ok=NO;break;}
                if(rule || ![file.pathExtension isEqual:@"swift"]){
                    if(!rule && target.explicitResources)continue;
                    NSString *parent=file.URLByDeletingLastPathComponent.lastPathComponent;
                    NSString *key=[parent hasSuffix:@".lproj"]?[parent stringByAppendingPathComponent:name]:name;
                    if(rule && rule->copy){
                        NSString *directory=[@(rule->path.c_str()) stringByDeletingLastPathComponent];
                        key=directory.length?[relative substringFromIndex:directory.length+1]:relative;
                    }else if(rule && !rule->locale.empty()){
                        auto lang=rule->locale=="@"?reader.locale:rule->locale;
                        if(lang.empty()){ok=NO;break;}
                        key=[NSString stringWithFormat:@"%@.lproj/%@",@(lang.c_str()),name];
                    }
                    if(!PackageAssetPath(key) || resources[key] || !size){ok=NO;break;}
                    NSData *bytes=[NSData dataWithContentsOfURL:file];
                    if(!bytes){ok=NO;break;}
                    resources[key]=[bytes base64EncodedStringWithOptions:0];continue;
                }
                if(![file.pathExtension isEqual:@"swift"] || [name isEqual:@"main.swift"] || name.length>100 || [name rangeOfString:@"^[A-Za-z_][A-Za-z0-9_+-]*[.]swift$" options:NSRegularExpressionSearch].location==NSNotFound || !size || [seen containsObject:name.lowercaseString]){ok=NO;break;}
                NSString *body=[NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nullptr];if(!body){ok=NO;break;}
                files[name]=body;[seen addObject:name.lowercaseString];
            }
            if(!ok)break;
            if(!reader.macroHosts.empty()){
                NSMutableDictionary *macros=[NSMutableDictionary dictionary];
                for(NSString *filename in files.allKeys){
                    NSString *source=files[filename];
                    if(![source containsString:@"#externalMacro"])continue;
                    std::vector<localpm::MacroBinding> bindings;
                    if(!localpm::macroDeclarations(source.UTF8String,bindings)){ok=NO;break;}
                    for(const auto &binding:bindings){
                        if(!reader.macroHosts.count(binding.host)){ok=NO;break;}
                        auto &host=reader.macroHosts.at(binding.host);
                        if(!localpm::safe(host)){ok=NO;break;}
                        NSURL *hostDir=[root URLByAppendingPathComponent:@(host.c_str())];
                        std::string value;bool found=false;
                        for(NSURL *impl in [fm contentsOfDirectoryAtURL:hostDir includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nullptr]){
                            if(![impl.pathExtension isEqual:@"swift"])continue;
                            NSString *body=[NSString stringWithContentsOfURL:impl encoding:NSUTF8StringEncoding error:nullptr];
                            if(body && binding.expansion(body.UTF8String,value)){found=true;break;}
                        }
                        NSString *key=@(binding.name.c_str());
                        if(!found || macros[key] || value.size()>18){ok=NO;break;}
                        macros[key]=@(value.c_str());
                    }
                    if(!ok)break;
                    files[filename]=@"// Expression macro handled by the local compiler adapter.\n";
                }
                if(macros.count){
                    NSMutableDictionary *details=[extras[module] mutableCopy] ?: [NSMutableDictionary dictionary];
                    details[@"macros"]=macros;extras[module]=details;
                }
            }
            for(auto &plugin:target.plugins){
                auto found=reader.tools.find(plugin);
                if(found==reader.tools.end() || !localpm::safe(found->second)){ok=NO;break;}
                NSURL *toolDir=[root URLByAppendingPathComponent:@(found->second.c_str()) isDirectory:YES];
                NSURL *source=nil;
                for(NSURL *item in [fm contentsOfDirectoryAtURL:toolDir includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nullptr]){
                    if([item.pathExtension isEqual:@"swift"]){if(source){ok=NO;break;}source=item;}
                }
                std::vector<localpm::CopyCommand> commands;
                NSData *script=source?[NSData dataWithContentsOfURL:source]:nil;
                if(!ok || !script.length || !localpm::CopyPlugin().run(std::string((const char *)script.bytes,script.length),commands)){ok=NO;break;}
                for(auto &command:commands){
                    NSString *name=@(command.output.c_str());
                    if(!PMComponent(name) || [seen containsObject:name.lowercaseString] || [name isEqual:@"main.swift"]){ok=NO;break;}
                    NSString *path=@(command.input.c_str());
                    BOOL relative=[path hasPrefix:@"@target/"];
                    NSURL *input=[(relative?folder:root) URLByAppendingPathComponent:relative?[path substringFromIndex:8]:path];
                    NSData *data=[NSData dataWithContentsOfURL:input];
                    if(!data){ok=NO;break;}
                    if([name.pathExtension isEqual:@"swift"]){
                        NSString *text=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                        if(!text){ok=NO;break;}
                        files[name]=text;
                    }else if(PMUnit(name) || PMHeader(name)){
                        NSString *text=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                        if(!text || native[name]){ok=NO;break;}
                        native[name]=text;
                    }else if(PackageAssetPath(name) && !resources[name])resources[name]=[data base64EncodedStringWithOptions:0];
                    else {ok=NO;break;}
                    [seen addObject:name.lowercaseString];
                }
                if(!ok)break;
            }
            if(native.count){
                if(files.count)break;
                NSMutableDictionary *details=[extras[module] mutableCopy] ?: [NSMutableDictionary dictionary];
                details[@"nativeSources"]=native;details[@"publicHeadersPath"]=@(target.headers.c_str());extras[module]=details;
            }
            if(!ok || (!files.count && !native.count))break;
            modules[module]=files;
            if(resources.count)assets[module]=resources;
        }
        if(modules.count==targets.size() && PackageAssetsValid(@{@"swiftPackages":modules,@"swiftAssets":assets}))
            {
                for(NSString *name in modules){
                    NSMutableDictionary *info=[extras[name] mutableCopy] ?: [NSMutableDictionary dictionary];
                    // The extraction UUID is not a package alias for a root-level manifest.
                    NSMutableOrderedSet *aliases=[NSMutableOrderedSet orderedSet];
                    if(!reader.packageName.empty())[aliases addObject:[@(reader.packageName.c_str()) lowercaseString]];
                    if(useFolderName)[aliases addObject:root.lastPathComponent.lowercaseString];
                    if(aliases.count)info[@"packageNames"]=aliases.array;
                    extras[name]=info;
                }
                NSMutableArray *paths=[NSMutableArray array];
                for(auto &dir:reader.local)[paths addObject:@(dir.c_str())];
                NSMutableArray *needs=[NSMutableArray array];
                for(auto &r:reader.needs)if(reader.macroHosts.empty() || (r.repo!="swiftlang/swift-syntax" && r.repo!="apple/swift-syntax"))[needs addObject:@[@(r.repo.c_str()),@(r.kind.c_str()),@(r.value.c_str())]];
                NSMutableDictionary *payload=[@{@"modules":modules,@"assets":assets,@"extras":extras,@"needs":needs,@"remote":remote,@"local":paths} mutableCopy];
                NSURL *lock=[root URLByAppendingPathComponent:@"Package.resolved"];
                if([fm fileExistsAtPath:lock.path])payload[@"lock"]=[NSData dataWithContentsOfURL:lock] ?: [NSData data];
                result=payload;
            }
    }
    return result;
}

static NSDictionary *PMReadTree(NSArray<NSURL *> *manifests,NSString **reason,NSURL *stage){
    NSURL *top=nil;
    for(NSURL *file in manifests)if(!top || file.pathComponents.count<top.pathComponents.count)top=file;
    if(!top){Fail(reason,@"Package.swift not found.");return nil;}
    NSString *base=top.URLByDeletingLastPathComponent.path;
    NSMutableDictionary *index=[NSMutableDictionary dictionary];
    for(NSURL *file in manifests){
        NSString *directory=file.URLByDeletingLastPathComponent.path;
        if(!Inside(directory,base)){Fail(reason,@"Expected a single root package.");return nil;}
        index[directory]=file;
    }
    NSMutableArray *queue=[NSMutableArray arrayWithObject:base],*requirements=[NSMutableArray array];
    NSMutableDictionary *result=[@{@"needs":requirements} mutableCopy];
    NSArray *groups=@[@"modules",@"assets",@"extras",@"remote"];
    for(NSString *key in groups)result[key]=[NSMutableDictionary dictionary];
    NSMutableSet *seen=[NSMutableSet setWithObject:base],*names=[NSMutableSet set];
    for(NSUInteger i=0;i<queue.count;i++){
        NSString *directory=queue[i];
        NSDictionary *pkg=PMReadManifest(index[directory],!stage || ![directory.lastPathComponent isEqual:stage.lastPathComponent]);
        if(!pkg){Fail(reason,[NSString stringWithFormat:@"Unsupported Package.swift or missing files in %@",directory.lastPathComponent]);return nil;}
        if(!i && pkg[@"lock"])result[@"lock"]=pkg[@"lock"];
        [requirements addObjectsFromArray:pkg[@"needs"]];
        for(NSString *module in pkg[@"modules"]){
            if([names containsObject:module.lowercaseString]){Fail(reason,[@"Duplicate module: " stringByAppendingString:module]);return nil;}
            [names addObject:module.lowercaseString];
        }
        for(NSString *key in groups)[result[key] addEntriesFromDictionary:pkg[key]];
        for(NSString *path in pkg[@"local"]){
            NSString *child=[directory stringByAppendingPathComponent:path];
            if(!index[child]){Fail(reason,[@"Missing local Package.swift: " stringByAppendingString:path]);return nil;}
            if(![seen containsObject:child]){[queue addObject:child];[seen addObject:child];}
        }
    }
    return result;
}

NSDictionary *ReadSwiftPackageZIP(NSURL *archive,NSString **reason) {
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *stage=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    if(![fm createDirectoryAtURL:stage withIntermediateDirectories:NO attributes:nil error:nullptr]){Fail(reason,@"Cannot create package staging directory.");return nil;}
    NSDictionary *result=nil;
    if(Extract(archive,stage,[NSMutableArray array],reason,YES)){
        NSMutableArray<NSURL *> *manifests=[NSMutableArray array];
        for(NSURL *file in [fm enumeratorAtURL:stage includingPropertiesForKeys:@[NSURLIsRegularFileKey] options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil]){
            if([file.lastPathComponent isEqual:@"Package.swift"]){NSNumber *regular=nil;[file getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nullptr];if(regular.boolValue)[manifests addObject:file];}
        }
        result=PMReadTree(manifests,reason,stage);
    }
    [fm removeItemAtURL:stage error:nullptr];return result;
}

// Snapshot only importable files while the selected folder's security scope is open.
static BOOL StageFolder(NSURL *folder,NSURL *stage,NSString **reason){
    NSUInteger copied=0;
    NSString *stageRoot=RealPath(stage.path);
    if(!stageRoot)return Fail(reason,@"Invalid staging directory.");
    NSString *root=RealPath(folder.path);
    if(!root || [folder.pathExtension isEqual:@"xcodeproj"])
        return Fail(reason,@"Выберите родительскую папку с .xcodeproj и исходниками.");
    __block NSError *issue=nil;
    NSArray *keys=@[NSURLIsSymbolicLinkKey,NSURLIsRegularFileKey,NSURLFileSizeKey];
    NSDirectoryEnumerator *scan=[NSFileManager.defaultManager enumeratorAtURL:folder includingPropertiesForKeys:keys options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:^BOOL(NSURL *file,NSError *error){issue=error;return NO;}];

    for(NSURL *file in scan){
        NSDictionary *meta=[file resourceValuesForKeys:keys error:nullptr];
        if(!meta || [meta[NSURLIsSymbolicLinkKey] boolValue])return Fail(reason,@"Недоступный файл или символическая ссылка.");
        if(![meta[NSURLIsRegularFileKey] boolValue]){
            if([@[@"DerivedData",@"build",@"xcuserdata"] containsObject:file.lastPathComponent])[scan skipDescendants];
            continue;
        }
        if(![@[@"pbxproj",@"storyboard",@"swift",@"m",@"mm",@"h",@"hpp",@"hh",@"hxx",@"inc",@"inl",@"plist",@"c",@"cpp",@"cc",@"cxx",@"metal",@"s"] containsObject:file.pathExtension.lowercaseString] &&
           !XcodeAssetPath(file.lastPathComponent) &&
           !([file.path containsString:@".storyboardc/"] && [file.pathExtension isEqual:@"nib"]) &&
           !([file.path containsString:@".xcassets/"] && [@[@"jpg",@"jpeg",@"png",@"json"] containsObject:file.pathExtension.lowercaseString]) &&
           !([file.lastPathComponent isEqual:@"Contents.json"] && [file.URLByDeletingLastPathComponent.pathExtension isEqual:@"colorset"]) &&
           ![file.lastPathComponent isEqual:@"Package.resolved"] && ![file.lastPathComponent isEqual:@"project.json"])continue;
        NSString *path=RealPath(file.path);
        if(!path || !Inside(path,root) || path.length<=root.length+1)return Fail(reason,@"Invalid project path.");
        NSString *relative=[path substringFromIndex:root.length+1];
        if(!SafePath(relative) || !meta[NSURLFileSizeKey])
            return Fail(reason,@"Недопустимый путь или файл недоступен.");
        NSURL *dest=[stage URLByAppendingPathComponent:relative isDirectory:NO];
        NSFileManager *fm=NSFileManager.defaultManager;
        NSError *error=nil;
        if(![fm createDirectoryAtURL:dest.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&error] ||
           ![fm copyItemAtURL:file toURL:dest error:&error])
            return Fail(reason,error.localizedDescription ?: file.lastPathComponent);
        NSNumber *regular=nil;
        if(![dest getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nullptr] || !regular.boolValue ||
           !Inside(RealPath(dest.path),stageRoot))return Fail(reason,@"Invalid copied file.");
        copied++;
    }
    if(issue || !copied)return Fail(reason,issue.localizedDescription ?: @"В папке нет исходников.");
    return YES;
}
