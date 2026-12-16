#import <Foundation/Foundation.h>
#include <zlib.h>
#include <stdint.h>
#include <sys/stat.h>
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
static BOOL Extract(NSURL *archive, NSURL *root, NSMutableArray<NSURL *> *links, NSString **reason, BOOL project=NO) {
    NSNumber *size = nil;
    if (![archive getResourceValue:&size forKey:NSURLFileSizeKey error:nullptr] ||
        size.unsignedLongLongValue > (project ? 32ULL*1024*1024 : MaxArchive)) return Fail(reason, @"ZIP exceeds 512 MB or is unreadable.");
    NSData *data = [NSData dataWithContentsOfURL:archive options:NSDataReadingMappedIfSafe error:nullptr];
    if (!data || data.length < 22 || data.length > MaxArchive) return Fail(reason, @"Invalid ZIP size.");
    const uint8_t *p = (const uint8_t *)data.bytes;
    uint64_t n = data.length, end = n-22, low = n > 65557 ? n-65557 : 0;
    for (;;) {
        if (R32(p+end)==0x06054b50 && end+22+R16(p+end+20)==n) break;
        if (end==low) return Fail(reason, @"ZIP end record missing.");
        --end;
    }
    uint16_t count = R16(p+end+10);
    uint32_t cdSize = R32(p+end+12), cd = R32(p+end+16);
    if (R16(p+end+4) || R16(p+end+6) || R16(p+end+8)!=count ||
        !count || count==65535 || (project && count>120) || !Fits(cd,cdSize,end) || (uint64_t)cd+cdSize!=end)
        return Fail(reason, @"Only single-volume ZIP32 is supported.");
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSMutableArray<NSDictionary *> *pending = [NSMutableArray array];
    uint64_t pos=cd, total=0;
    for (uint32_t i=0; i<count; ++i) {
        @autoreleasepool {
            if (!Fits(pos,46,end) || R32(p+pos)!=0x02014b50) return Fail(reason, @"Invalid central directory.");
            const uint8_t *h=p+pos;
            uint16_t flags=R16(h+8), method=R16(h+10), nl=R16(h+28), xl=R16(h+30), cl=R16(h+32);
            uint32_t crc=R32(h+16), packed=R32(h+20), plain=R32(h+24), off=R32(h+42);
            uint16_t kind=(R32(h+38)>>16)&0170000;
            uint64_t next=pos+46+nl+xl+cl;
            if (next>end || R16(h+34) || (flags & ~(uint16_t)0x080e) || (method!=0 && method!=8) ||
                plain>MaxEntry || total+plain>MaxTotal || (project && (plain>4*1024*1024 || total+plain>32ULL*1024*1024)) || !nl)
                return Fail(reason, @"Unsupported ZIP entry or extraction size limit exceeded.");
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
            if (symlink && plain>4096) return Fail(reason,@"Invalid symbolic link.");
            NSMutableData *body=[NSMutableData dataWithLength:MAX(plain,1U)];
            if (method==0) {
                if (packed!=plain) return Fail(reason,@"Stored ZIP size mismatch.");
                if (plain) memcpy(body.mutableBytes,p+start,plain);
            } else {
                z_stream z={}; z.next_in=(Bytef *)(p+start); z.avail_in=packed;
                z.next_out=(Bytef *)body.mutableBytes; z.avail_out=(uInt)body.length;
                if (inflateInit2(&z,-MAX_WBITS)!=Z_OK) return Fail(reason,@"Cannot initialize inflater.");
                int status=inflate(&z,Z_FINISH);
                BOOL good=status==Z_STREAM_END && z.total_out==plain && z.total_in==packed;
                inflateEnd(&z);
                if (!good) return Fail(reason,@"Invalid compressed ZIP data.");
            }
            body.length=plain;
            if ((uint32_t)crc32(0,(const Bytef *)body.bytes,plain)!=crc) return Fail(reason,@"ZIP CRC mismatch.");
            if (symlink) {
                NSString *target=[[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
                if (!target.length || [target hasPrefix:@"/"] || [target containsString:@"\\"] ||
                    [target rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound)
                    return Fail(reason,@"Unsafe symbolic link target.");
                NSString *lexical=[[dest.URLByDeletingLastPathComponent.path stringByAppendingPathComponent:target] stringByStandardizingPath];
                if (!Inside(lexical,root.path.stringByStandardizingPath)) return Fail(reason,@"Symbolic link escapes archive.");
                [pending addObject:@{@"url":dest,@"target":target}];
            } else if (![body writeToURL:dest options:NSDataWritingWithoutOverwriting error:&err])
                return Fail(reason,err.localizedDescription);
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

extern BOOL ProjectSettingsValid(NSDictionary *);
extern BOOL ProjectFileNameValid(NSString *);
NSDictionary *ReadProjectZIP(NSURL *archive, NSString **reason) {
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *stage=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    if (![fm createDirectoryAtURL:stage withIntermediateDirectories:NO attributes:nil error:nullptr]) {
        Fail(reason,@"Cannot create import staging directory."); return nil;
    }
    NSDictionary *result=nil;
    if (Extract(archive,stage,[NSMutableArray array],reason,YES)) {
        NSMutableDictionary *sources=[NSMutableDictionary dictionary];
        BOOL ok=YES;
        for (NSURL *file in [fm contentsOfDirectoryAtURL:stage includingPropertiesForKeys:@[NSURLIsRegularFileKey] options:0 error:nullptr]) {
            NSString *name=file.lastPathComponent;
            if ([name isEqualToString:@"project.json"]) continue;
            NSNumber *regular=nil;
            [file getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nullptr];
            if (!regular.boolValue || !ProjectFileNameValid(name)) { ok=NO; break; }
            NSString *source=[NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nullptr];
            if (!source || source.length>2*1024*1024) { ok=NO; break; }
            sources[name]=source;
        }
        NSData *data=[NSData dataWithContentsOfURL:[stage URLByAppendingPathComponent:@"project.json"]];
        id settings=data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nullptr] : nil;
        if (ok && sources[@"main.m"] && sources.count<=100 && [settings isKindOfClass:NSDictionary.class] && ProjectSettingsValid(settings))
            result=@{@"sources":sources,@"settings":settings};
        else Fail(reason,@"Invalid project ZIP: expected main.m, flat .m/.h files and project.json.");
    }
    [fm removeItemAtURL:stage error:nullptr];
    return result;
}
