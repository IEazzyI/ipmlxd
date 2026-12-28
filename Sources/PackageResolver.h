#pragma once
#import <CommonCrypto/CommonDigest.h>
extern NSDictionary *ReadBinaryZIP(NSData *,NSString *,NSString **);
static NSString *PMDigest(NSData *data){
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes,(CC_LONG)data.length,hash);
    NSMutableString *hex=[NSMutableString string];
    for(unsigned char byte:hash)[hex appendFormat:@"%02x",byte];
    return hex;
}
#include "LocalVersions.hpp"

// Called only on a background queue. Download to disk before reading a bounded response.
static NSData *PMFetch(NSString *url,NSUInteger limit){
    NSURLSessionConfiguration *config=NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.timeoutIntervalForRequest=15;config.timeoutIntervalForResource=40;
    NSURLSession *session=[NSURLSession sessionWithConfiguration:config];
    dispatch_semaphore_t done=dispatch_semaphore_create(0);
    __block NSData *data=nil;
    NSURLSessionDownloadTask *task=[session downloadTaskWithURL:[NSURL URLWithString:url] completionHandler:^(NSURL *file,NSURLResponse *response,NSError *error){
        NSNumber *size=nil;
        if(!error && file && [(NSHTTPURLResponse *)response statusCode]==200 &&
           [file getResourceValue:&size forKey:NSURLFileSizeKey error:nullptr] && size.unsignedLongLongValue<=limit)
            data=[NSData dataWithContentsOfURL:file options:NSDataReadingMappedIfSafe error:nullptr];
        dispatch_semaphore_signal(done);
    }];
    [task resume];
    BOOL timedOut=dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,45*NSEC_PER_SEC))!=0;
    [session invalidateAndCancel];
    return timedOut?nil:data;
}
static BOOL PMString(id obj){return [obj isKindOfClass:NSString.class] && [obj length]>0;}
static BOOL PMSHA(id sha){
    return PMString(sha) && [sha length]==40 && [sha rangeOfString:@"^[a-f0-9]{40}$" options:NSRegularExpressionSearch].location!=NSNotFound;
}
static BOOL PMNeeds(NSDictionary *pkg,localpm::Needs &out){
    id rows=pkg[@"needs"];
    if(![rows isKindOfClass:NSArray.class] || [rows count]>64)return NO;
    for(NSArray *row in rows){
        if(![row isKindOfClass:NSArray.class] || row.count!=3 || !PMString(row[0]) || !PMString(row[1]) || !PMString(row[2]))return NO;
        NSString *repo=row[0];
        if(repo.length>210 || [repo rangeOfString:@"^(gitlab[.]com:)?[a-zA-Z0-9_.-]+(/[a-zA-Z0-9_.-]+)+$" options:NSRegularExpressionSearch].location==NSNotFound ||
           [repo containsString:@".."] || [repo containsString:@"/./"])return NO;
        localpm::Requirement req{repo.UTF8String,[row[1] UTF8String],[row[2] UTF8String]};
        if(!req.valid())return NO;
        out.push_back(req);
    }
    return YES;
}
static NSString *PMURL(NSString *key){
    return [key hasPrefix:@"gitlab.com:"]?[@"https://gitlab.com/" stringByAppendingString:[key substringFromIndex:11]]:[@"https://github.com/" stringByAppendingString:key];
}
static NSDictionary *PMLock(NSData *data){
    id json=[NSJSONSerialization JSONObjectWithData:data options:0 error:nullptr];
    if(![json isKindOfClass:NSDictionary.class])return nil;
    if([json[@"version"] isEqual:@1]){
        if(![json[@"object"] isKindOfClass:NSDictionary.class] || ![json[@"object"][@"pins"] isKindOfClass:NSArray.class])return nil;
        NSMutableArray *pins=[NSMutableArray array];
        for(id pin in json[@"object"][@"pins"]){
            if(![pin isKindOfClass:NSDictionary.class] || !PMString(pin[@"repositoryURL"]) || ![pin[@"state"] isKindOfClass:NSDictionary.class])return nil;
            [pins addObject:@{@"location":pin[@"repositoryURL"],@"state":pin[@"state"]}];
        }
        return @{@"version":@2,@"pins":pins};
    }
    return [@[@2,@3] containsObject:json[@"version"]] && [json[@"pins"] isKindOfClass:NSArray.class]?json:nil;
}
static NSDictionary *PMResolve(NSDictionary *root,NSData *(^fetch)(NSString *,NSUInteger),NSString **error){
    NSMutableDictionary *cache=[NSMutableDictionary dictionary],*locks=[NSMutableDictionary dictionary];
    if(root[@"lock"]){
        id json=PMLock(root[@"lock"]);
        if(![json isKindOfClass:NSDictionary.class] || ![@[@2,@3] containsObject:json[@"version"]] || ![json[@"pins"] isKindOfClass:NSArray.class]){
            *error=@"Package.resolved — требуется формат v1, v2 или v3";return nil;
        }
        for(id pin in json[@"pins"]){
            if(![pin isKindOfClass:NSDictionary.class] || !PMString(pin[@"location"]) || ![pin[@"state"] isKindOfClass:NSDictionary.class] ||
                !PMSHA(pin[@"state"][@"revision"])){*error=@"Invalid Package.resolved pin";return nil;}
            NSString *url=pin[@"location"];
            if([url hasSuffix:@"/"])url=[url substringToIndex:url.length-1];
            if([url hasSuffix:@".git"])url=[url substringToIndex:url.length-4];
            if([url hasPrefix:@"https://github.com/"])url=url.lowercaseString;
            if(locks[url]){*error=@"Duplicate Package.resolved pin";return nil;}
            locks[url]=pin[@"state"];
        }
    }
    std::map<std::string,std::vector<localpm::Candidate>> known;
    NSString *issue=nil;
    NSTimeInterval deadline=NSProcessInfo.processInfo.systemUptime+150;
    int requests=96;
    auto get=[&](NSString *url,NSUInteger limit)->NSData *{
        if(--requests<0 || NSProcessInfo.processInfo.systemUptime>deadline)return nil;
        NSData *data=fetch(url,limit);
        if(data.length>limit)return nil;
        return data;
    };
    auto tags=[&](const localpm::Requirement &req){
        auto repo=req.repo;
        bool ref=req.kind=="branch" || req.kind=="revision";
        auto key=repo+(ref?"#"+req.kind+":"+req.value:"");
        if(known.count(key))return known[key];
        auto &options=known[key];
        NSString *name=@(repo.c_str()),*value=@(req.value.c_str());
        BOOL gl=[name hasPrefix:@"gitlab.com:"];
        NSString *project=gl?[[name substringFromIndex:11] stringByReplacingOccurrencesOfString:@"/" withString:@"%2F"]:name;
        NSString *api=gl?[NSString stringWithFormat:@"https://gitlab.com/api/v4/projects/%@/repository",project]:[@"https://api.github.com/repos/" stringByAppendingString:name];
        NSDictionary *state=locks[gl?PMURL(name):PMURL(name).lowercaseString];
        if(state){
            NSString *sha=state[@"revision"],*ver=state[@"version"];
            localpm::Version v;
            if(ref && ((req.kind=="revision" && [value isEqual:sha]) || (req.kind=="branch" && [value isEqual:state[@"branch"]])))
                options.push_back({{},sha.UTF8String,req.value,req.kind});
            else if(!ref && PMString(ver) && localpm::version(ver.UTF8String,v))
                options.push_back({v,sha.UTF8String,ver.UTF8String});
            return options;
        }
        if(req.kind=="revision"){
            options.push_back({{},req.value,req.value,req.kind});return options;
        }
        if(req.kind=="branch"){
            NSString *encoded=[value stringByReplacingOccurrencesOfString:@"/" withString:@"%2F"];
            NSData *data=get([NSString stringWithFormat:@"%@/branches/%@",api,encoded],1024*1024);
            id row=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nullptr]:nil;
            if([row isKindOfClass:NSDictionary.class] && [row[@"commit"] isKindOfClass:NSDictionary.class]){
                NSString *sha=row[@"commit"][gl?@"id":@"sha"];
                if(PMSHA(sha))options.push_back({{},sha.UTF8String,req.value,req.kind});
            }
        }else for(int page=1;page<=3;page++){
            NSString *path=page==1?@"/tags?per_page=100":[NSString stringWithFormat:@"/tags?per_page=100&page=%d",page];
            NSData *data=get([api stringByAppendingString:path],1024*1024);
            id rows=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nullptr]:nil;
            if(![rows isKindOfClass:NSArray.class])break;
            for(id row in rows){
                if(![row isKindOfClass:NSDictionary.class] || ![row[@"commit"] isKindOfClass:NSDictionary.class])continue;
                NSString *tag=row[@"name"],*sha=row[@"commit"][gl?@"id":@"sha"];
                if(!PMString(tag) || !PMSHA(sha))continue;
                NSString *number=[tag hasPrefix:@"v"]?[tag substringFromIndex:1]:tag;
                localpm::Version v;
                if(localpm::version(number.UTF8String,v))options.push_back({v,sha.UTF8String,tag.UTF8String});
            }
            if([rows count]<100)break;
        }
        if(options.empty())issue=[NSString stringWithFormat:@"Нет подходящих тегов или ветки %@. Проверьте сеть и лимиты API.",name];
        return options;
    };
    auto load=[&](const std::string &repo,const localpm::Candidate &c,localpm::Needs &needs){
        NSString *sha=@(c.sha.c_str()),*name=@(repo.c_str());
        NSString *cacheKey=[NSString stringWithFormat:@"%@#%@",name,sha];
        NSDictionary *pkg=cache[cacheKey];
        if(!pkg){
            NSString *path=[name hasPrefix:@"gitlab.com:"]?
                [NSString stringWithFormat:@"https://gitlab.com/api/v4/projects/%@/repository/archive.zip?sha=%@",[[name substringFromIndex:11] stringByReplacingOccurrencesOfString:@"/" withString:@"%2F"],sha]:
                [NSString stringWithFormat:@"https://codeload.github.com/%@/zip/%@",name,sha];
            NSData *zip=get(path,NSUIntegerMax);
            NSURL *temp=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
            NSString *why=nil;
            if(zip && [zip writeToURL:temp atomically:YES])pkg=ReadSwiftPackageZIP(temp,&why);
            [NSFileManager.defaultManager removeItemAtURL:temp error:nullptr];
            if(!pkg){issue=[NSString stringWithFormat:@"%@ %@ — %@",name,@(c.tag.c_str()),why ?: @"Ошибка загрузки или превышен лимит"];return false;}
            cache[cacheKey]=pkg;
        }
        return PMNeeds(pkg,needs)==YES;
    };
    localpm::Needs needs;if(!PMNeeds(root,needs)){*error=@"Invalid dependency requirements";return nil;}
    localpm::Picks picks;int budget=64;
    if(!localpm::solve(needs,picks,budget,tags,load)){
        *error=issue ?: @"Не найден совместимый набор версий. Проверьте ограничения и число зависимостей.";return nil;
    }
    NSMutableDictionary *modules=[root[@"modules"] mutableCopy],*assets=[root[@"assets"] mutableCopy];
    NSMutableDictionary *extras=[root[@"extras"] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableDictionary *remote=[root[@"remote"] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableArray *versions=[NSMutableArray array];
    NSMutableArray *pins=[NSMutableArray array],*owned=[NSMutableArray array];
    NSMutableSet *identities=[NSMutableSet set];
    for(auto &entry:picks){
        NSString *url=PMURL(@(entry.first.c_str())),*tag=@(entry.second.tag.c_str());
        NSString *identity=url.lastPathComponent.lowercaseString;
        if([identities containsObject:identity]){*error=@"Duplicate package identity";return nil;}
        [identities addObject:identity];
        NSMutableDictionary *state=[@{@"revision":@(entry.second.sha.c_str())} mutableCopy];
        if(entry.second.refKind=="branch")state[@"branch"]=tag;
        if(entry.second.refKind.empty())state[@"version"]=[tag hasPrefix:@"v"]?[tag substringFromIndex:1]:tag;
        [pins addObject:@{@"identity":identity,@"kind":@"remoteSourceControl",@"location":url,@"state":state}];
        NSDictionary *pkg=cache[[NSString stringWithFormat:@"%@#%@",@(entry.first.c_str()),@(entry.second.sha.c_str())]];
        for(NSString *module in [[pkg[@"modules"] allKeys] sortedArrayUsingSelector:@selector(compare:)]){
            if(modules[module]){*error=[NSString stringWithFormat:@"Повтор модуля %@",module];return nil;}
            modules[module]=pkg[@"modules"][module];[owned addObject:module];
        }
        if(pkg[@"remote"])[remote addEntriesFromDictionary:pkg[@"remote"]];
        for(NSString *module in [[pkg[@"modules"] allKeys] sortedArrayUsingSelector:@selector(compare:)]){
            NSMutableDictionary *info=[pkg[@"extras"][module] mutableCopy] ?: [NSMutableDictionary dictionary];
            info[@"packageNames"]=[(info[@"packageNames"] ?: @[]) arrayByAddingObject:identity];
            extras[module]=info;
        }
        [assets addEntriesFromDictionary:pkg[@"assets"]];
        [versions addObject:[NSString stringWithFormat:@"%@ %@",@(entry.first.c_str()),state[@"version"] ?: tag]];
    }
    for(NSString *module in remote){
        NSArray *spec=remote[module];
        NSString *url=spec[0];
        if(![url hasPrefix:@"https://github.com/"] && ![url hasPrefix:@"https://gitlab.com/"]){*error=@"Invalid binary source";return nil;}
        NSData *bytes=get(url,NSUIntegerMax);
        if(!bytes.length || ![PMDigest(bytes) isEqual:spec[1]]){
            *error=[NSString stringWithFormat:@"%@ — %@",module,bytes.length?@"SHA-256 mismatch":@"Download failed"];return nil;
        }
        NSString *failure=nil;
        NSDictionary *slice=ReadBinaryZIP(bytes,module,&failure);
        if(!slice){*error=failure ?: @"Invalid XCFramework ZIP";return nil;}
        NSMutableDictionary *meta=[slice mutableCopy];
        if(extras[module])[meta addEntriesFromDictionary:extras[module]];
        extras[module]=meta;
    }
    return @{@"modules":modules,@"assets":assets,@"products":root[@"products"] ?: @[],@"versions":versions,@"extras":extras,@"graph":@{@"needs":root[@"needs"],@"products":root[@"products"] ?: @[],@"owned":owned,@"roots":[[root[@"modules"] allKeys] sortedArrayUsingSelector:@selector(compare:)],@"resolved":@{@"version":@2,@"pins":pins}}};
}

static NSDictionary *PMGraph(NSDictionary *settings){
    NSDictionary *g=settings[@"swiftGraph"];
    if(![g isKindOfClass:NSDictionary.class] || ![g[@"owned"] isKindOfClass:NSArray.class] ||
       ![g[@"resolved"] isKindOfClass:NSDictionary.class] || ![NSJSONSerialization isValidJSONObject:g[@"resolved"]])return nil;
    if(![g[@"resolved"][@"pins"] isKindOfClass:NSArray.class])return nil;
    for(id pin in g[@"resolved"][@"pins"])if(![pin isKindOfClass:NSDictionary.class] || !PMString(pin[@"location"]))return nil;
    localpm::Needs needs;
    if(!PMNeeds(g,needs) || needs.empty())return nil;
    if(g[@"products"] && ![g[@"products"] isKindOfClass:NSArray.class])return nil;
    for(id product in g[@"products"])if(!PMString(product))return nil;
    for(id module in g[@"owned"])if(!PMString(module) || !settings[@"swiftPackages"][module])return nil;
    return g;
}
