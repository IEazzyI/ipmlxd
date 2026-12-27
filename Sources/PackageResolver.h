#pragma once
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
            data=[NSData dataWithContentsOfURL:file];
        dispatch_semaphore_signal(done);
    }];
    [task resume];
    BOOL timedOut=dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,45*NSEC_PER_SEC))!=0;
    [session invalidateAndCancel];
    return timedOut?nil:data;
}
static void PMNeeds(NSDictionary *pkg,localpm::Needs &out){
    for(NSArray *row in pkg[@"needs"])
        out.push_back({[row[0] UTF8String],[row[1] UTF8String],[row[2] UTF8String]});
}
static NSDictionary *PMResolve(NSDictionary *root,NSData *(^fetch)(NSString *,NSUInteger),NSString **error){
    NSMutableDictionary *cache=[NSMutableDictionary dictionary];
    std::map<std::string,std::vector<localpm::Candidate>> known;
    NSString *issue=nil;
    NSUInteger remaining=64*1024*1024;
    NSTimeInterval deadline=NSProcessInfo.processInfo.systemUptime+150;
    int requests=24;
    auto get=[&](NSString *url,NSUInteger limit)->NSData *{
        if(--requests<0 || !remaining || NSProcessInfo.processInfo.systemUptime>deadline)return nil;
        NSData *data=fetch(url,MIN(limit,remaining));
        if(data.length>remaining || data.length>limit)return nil;
        remaining-=data.length;return data;
    };
    auto tags=[&](const std::string &repo){
        if(known.count(repo))return known[repo];
        auto &options=known[repo];
        NSString *name=@(repo.c_str());
        NSData *data=get([NSString stringWithFormat:@"https://api.github.com/repos/%@/tags?per_page=100",name],1024*1024);
        id rows=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nullptr]:nil;
        if([rows isKindOfClass:NSArray.class])for(id row in rows){
            if(![row isKindOfClass:NSDictionary.class] || ![row[@"commit"] isKindOfClass:NSDictionary.class])continue;
            NSString *tag=row[@"name"],*sha=row[@"commit"][@"sha"];
            if(![tag isKindOfClass:NSString.class] || ![sha isKindOfClass:NSString.class] || sha.length!=40 ||
               [sha rangeOfString:@"^[a-f0-9]{40}$" options:NSRegularExpressionSearch].location==NSNotFound)continue;
            NSString *number=[tag hasPrefix:@"v"]?[tag substringFromIndex:1]:tag;
            localpm::Version v;
            if(localpm::version(number.UTF8String,v))options.push_back({v,sha.UTF8String,tag.UTF8String});
        }
        if(options.empty())issue=[NSString stringWithFormat:@"Нет доступных тегов %@. Проверьте сеть и лимит GitHub.",name];
        return options;
    };
    auto load=[&](const std::string &repo,const localpm::Candidate &c,localpm::Needs &needs){
        NSString *sha=@(c.sha.c_str()),*name=@(repo.c_str());
        NSDictionary *pkg=cache[sha];
        if(!pkg){
            NSData *zip=get([NSString stringWithFormat:@"https://codeload.github.com/%@/zip/%@",name,sha],32*1024*1024);
            NSURL *temp=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
            NSString *why=nil;
            if(zip && [zip writeToURL:temp atomically:YES])pkg=ReadSwiftPackageZIP(temp,&why);
            [NSFileManager.defaultManager removeItemAtURL:temp error:nullptr];
            if(!pkg){issue=[NSString stringWithFormat:@"%@ %@ — %@",name,@(c.tag.c_str()),why ?: @"Ошибка загрузки или превышен лимит"];return false;}
            cache[sha]=pkg;
        }
        PMNeeds(pkg,needs);return true;
    };
    localpm::Needs needs;PMNeeds(root,needs);
    localpm::Picks picks;int budget=16;
    if(!localpm::solve(needs,picks,budget,tags,load)){
        *error=issue ?: @"Не найден совместимый набор версий. Проверьте ограничения и число зависимостей.";return nil;
    }
    NSMutableDictionary *modules=[root[@"modules"] mutableCopy],*assets=[root[@"assets"] mutableCopy];
    NSMutableArray *versions=[NSMutableArray array];
    for(auto &entry:picks){
        NSDictionary *pkg=cache[@(entry.second.sha.c_str())];
        for(NSString *module in pkg[@"modules"]){
            if(modules[module]){*error=[NSString stringWithFormat:@"Повтор модуля %@",module];return nil;}
            modules[module]=pkg[@"modules"][module];
        }
        [assets addEntriesFromDictionary:pkg[@"assets"]];
        [versions addObject:[NSString stringWithFormat:@"%@ %@",@(entry.first.c_str()),@(entry.second.tag.c_str())]];
    }
    return @{@"modules":modules,@"assets":assets,@"versions":versions};
}
