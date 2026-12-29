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

static NSString *CheckPackageVersions(NSURL *dir){
    NSString *reason=nil;
    NSURL *zip=[dir URLByAppendingPathComponent:@"VersionTest.zip"];
    NSString *manifest=@"let package = Package(name: \"Root\", dependencies: [.package(url: \"https://github.com/example/base.git\", from: \"1.1.0\")], targets: [.target(name: \"Root\")])";
    if(!WriteProjectZIP(zip,@{@"Package.swift":[manifest dataUsingEncoding:NSUTF8StringEncoding],@"Sources/Root/R.swift":[@"import Base" dataUsingEncoding:NSUTF8StringEncoding]},nullptr))return @"Root ZIP";
    NSDictionary *root=ReadSwiftPackageZIP(zip,&reason);
    if([root[@"needs"] count]!=1)return reason ?: @"Manifest dependencies";
    NSURL *lib=[dir URLByAppendingPathComponent:@"BaseTest.zip"];
    if(!WriteProjectZIP(lib,@{@"Package.swift":[@"// fixture" dataUsingEncoding:NSUTF8StringEncoding],@"Sources/Base/B.swift":[@"public let n = 1" dataUsingEncoding:NSUTF8StringEncoding]},nullptr))return @"Library ZIP";
    NSString *sha=@"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    NSString *major=@"dddddddddddddddddddddddddddddddddddddddd";
    NSData *tags=[NSJSONSerialization dataWithJSONObject:@[@{@"name":@"2.0.0",@"commit":@{@"sha":major}},@{@"name":@"v1.2.0",@"commit":@{@"sha":sha}}] options:0 error:nullptr];
    NSData *(^fixture)(NSString *,NSUInteger)=^NSData *(NSString *url,NSUInteger limit){
        if([url isEqual:@"https://api.github.com/repos/example/base/tags?per_page=100"])return tags;
        if([url isEqual:[@"https://codeload.github.com/example/base/zip/" stringByAppendingString:major]])return [NSData dataWithContentsOfURL:lib];
        if([url isEqual:[@"https://codeload.github.com/example/base/zip/" stringByAppendingString:sha]])return [NSData dataWithContentsOfURL:lib];
        return nil;
    };
    NSDictionary *resolved=PMResolve(root,fixture,&reason);
    if(!resolved)return reason ?: @"Version resolution failed";
    if(!resolved[@"modules"][@"Base"])return @"Missing Base module";
    NSArray *pins=resolved[@"graph"][@"resolved"][@"pins"];
    NSDictionary *state=[pins firstObject][@"state"];
    if(pins.count!=1 || ![state[@"version"] isEqual:@"1.2.0"] || ![state[@"revision"] isEqual:sha])
        return [NSString stringWithFormat:@"Expected 1.2.0 at %@, got %@",sha,pins];
    if(![resolved[@"versions"] isEqual:@[@"example/base 1.2.0"]])
        return [NSString stringWithFormat:@"Expected example/base 1.2.0, got %@",resolved[@"versions"]];
    NSMutableDictionary *bad=[root mutableCopy];
    bad[@"needs"]=@[root[@"needs"][0],@[@"example/base",@"exact",@"2.0.0"]];
    reason=nil;
    if(PMResolve(bad,fixture,&reason))return @"Accepted incompatible versions";
    return nil;
}
