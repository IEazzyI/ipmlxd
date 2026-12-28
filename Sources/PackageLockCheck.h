#pragma once
static NSString *CheckPackageLock(NSURL *dir){
    NSString *reason=nil;
    NSString *sha=@"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
    NSString *next=@"cccccccccccccccccccccccccccccccccccccccc";
    NSURL *archive=[dir URLByAppendingPathComponent:@"GitLab.zip"];
    if(!WriteProjectZIP(archive,@{@"Package.swift":[@"// local" dataUsingEncoding:NSUTF8StringEncoding],@"Sources/Lib/File.swift":[@"public let value = 2" dataUsingEncoding:NSUTF8StringEncoding]},nullptr))return @"GitLab fixture";
    NSMutableDictionary *input=[@{@"modules":@{},@"assets":@{},@"needs":@[@[@"gitlab.com:team/lib",@"branch",@"feature/test"]]} mutableCopy];
    __block NSString *revision=sha;
    __block int calls=0;
    NSData *(^mock)(NSString *,NSUInteger)=^NSData *(NSString *url,NSUInteger limit){
        if([url isEqual:@"https://gitlab.com/api/v4/projects/team%2Flib/repository/branches/feature%2Ftest"]){
            ++calls;
            return [NSJSONSerialization dataWithJSONObject:@{@"commit":@{@"id":revision}} options:0 error:nullptr];
        }
        if([url hasPrefix:@"https://gitlab.com/api/v4/projects/team%2Flib/repository/archive.zip?sha="] &&
           ([url hasSuffix:sha] || [url hasSuffix:next]))return [NSData dataWithContentsOfURL:archive];
        return nil;
    };
    NSDictionary *one=PMResolve(input,mock,&reason);
    if(!one || calls!=1)return reason ?: @"GitLab branch";
    input[@"lock"]=[NSJSONSerialization dataWithJSONObject:one[@"graph"][@"resolved"] options:0 error:nullptr];
    revision=next;
    NSDictionary *pinned=PMResolve(input,mock,&reason);
    if(!pinned)return reason ?: @"Cannot read lock";
    if(calls!=1)return @"Pinned branch fetched again";
    if(![pinned[@"graph"][@"resolved"][@"pins"][0][@"state"][@"revision"] isEqual:sha])return @"Locked revision changed";
    if(![one isEqual:pinned]){
        for(NSString *key in one)if(![one[key] isEqual:pinned[key]])
            return [NSString stringWithFormat:@"Lock drift in %@: %@ vs %@",key,one[key],pinned[key]];
        return @"Lock drift: extra fields";
    }
    [input removeObjectForKey:@"lock"];
    NSDictionary *fresh=PMResolve(input,mock,&reason);
    if(calls!=2 || ![fresh[@"graph"][@"resolved"][@"pins"][0][@"state"][@"revision"] isEqual:next])return @"Update";
    input[@"needs"]=@[@[@"gitlab.com:team/lib",@"revision",sha]];
    NSDictionary *fixed=PMResolve(input,mock,&reason);
    return fixed[@"modules"][@"Lib"] && calls==2 ? nil : @"Revision lookup";
}
