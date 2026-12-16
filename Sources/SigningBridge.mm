#import <Foundation/Foundation.h>
#import <Security/Security.h>
#include "bundle.h"
#include <openssl/pkcs12.h>
#include <openssl/cms.h>
#include <openssl/provider.h>
#include <openssl/err.h>
#include <memory>
#include <mutex>

extern BOOL ExtractGeneratedIPA(NSURL *,NSURL *,NSString **);
extern BOOL WriteProjectZIP(NSURL *,NSDictionary<NSString *,NSData *> *,NSError **);
static std::mutex signingLock;
static NSDictionary *KeyQuery(NSString *account) {
    return @{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,(__bridge id)kSecAttrService:@"com.ipmlxd.signing.v1",(__bridge id)kSecAttrAccount:account};
}
NSData *SigningData(NSString *account) {
    NSMutableDictionary *query=[KeyQuery(account) mutableCopy];query[(__bridge id)kSecReturnData]=@YES;query[(__bridge id)kSecMatchLimit]=(__bridge id)kSecMatchLimitOne;
    CFTypeRef result=nullptr;OSStatus status=SecItemCopyMatching((__bridge CFDictionaryRef)query,&result);
    return status==errSecSuccess ? CFBridgingRelease(result) : nil;
}
BOOL StoreSigningData(NSString *account,NSData *data) {
    NSDictionary *query=KeyQuery(account);
    if(!data){OSStatus status=SecItemDelete((__bridge CFDictionaryRef)query);return status==errSecSuccess || status==errSecItemNotFound;}
    OSStatus status=SecItemUpdate((__bridge CFDictionaryRef)query,(__bridge CFDictionaryRef)@{(__bridge id)kSecValueData:data});
    if(status==errSecItemNotFound){
        NSMutableDictionary *item=[query mutableCopy];item[(__bridge id)kSecValueData]=data;item[(__bridge id)kSecAttrAccessible]=(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly;
        status=SecItemAdd((__bridge CFDictionaryRef)item,nullptr);
    }
    return status==errSecSuccess;
}
static BOOL Fail(NSString **reason,NSString *message){if(reason)*reason=message;return NO;}
static BOOL ReadP12(NSData *data,NSString *password,NSData **certificate,NSString **reason) {
    if(!data.length || data.length>2*1024*1024)return Fail(reason,@"Invalid PKCS#12 size.");
    static OSSL_PROVIDER *def=OSSL_PROVIDER_load(nullptr,"default");
    static OSSL_PROVIDER *legacy=OSSL_PROVIDER_load(nullptr,"legacy");
    (void)def;(void)legacy;
    const unsigned char *p=(const unsigned char *)data.bytes;
    PKCS12 *raw=d2i_PKCS12(nullptr,&p,(long)data.length);
    std::unique_ptr<PKCS12,decltype(&PKCS12_free)> p12(raw,PKCS12_free);
    EVP_PKEY *key=nullptr;X509 *cert=nullptr;STACK_OF(X509) *chain=nullptr;
    BOOL ok=raw && p==(const unsigned char *)data.bytes+data.length && PKCS12_parse(raw,password.UTF8String ?: "",&key,&cert,&chain)==1;
    if(ok)ok=key && cert && X509_check_private_key(cert,key)==1 && X509_cmp_current_time(X509_get0_notBefore(cert))<0 && X509_cmp_current_time(X509_get0_notAfter(cert))>0;
    if(ok && certificate){
        unsigned char *der=nullptr;int n=i2d_X509(cert,&der);
        if(n>0 && der)*certificate=[NSData dataWithBytes:der length:(NSUInteger)n];else ok=NO;
        OPENSSL_free(der);
    }
    EVP_PKEY_free(key);X509_free(cert);sk_X509_pop_free(chain,X509_free);ERR_clear_error();
    return ok ? YES : Fail(reason,@"Invalid password, missing private key or expired certificate.");
}
BOOL ValidateSigningP12(NSData *data,NSString *password,NSString **reason) {
    std::lock_guard<std::mutex> guard(signingLock);return ReadP12(data,password,nullptr,reason);
}
static NSDictionary *ReadProfile(NSData *data,NSString **reason) {
    if(!data.length || data.length>2*1024*1024){Fail(reason,@"Invalid provisioning profile size.");return nil;}
    const unsigned char *p=(const unsigned char *)data.bytes;
    std::unique_ptr<CMS_ContentInfo,decltype(&CMS_ContentInfo_free)> cms(d2i_CMS_ContentInfo(nullptr,&p,(long)data.length),CMS_ContentInfo_free);
    std::unique_ptr<BIO,decltype(&BIO_free)> out(BIO_new(BIO_s_mem()),BIO_free);
    // Verify CMS signature integrity; iOS performs the authoritative Apple trust,
    // device eligibility and revocation checks at installation.
    if(!cms || !out || p!=(const unsigned char *)data.bytes+data.length || CMS_verify(cms.get(),nullptr,nullptr,nullptr,out.get(),CMS_BINARY|CMS_NO_SIGNER_CERT_VERIFY)!=1) {
        ERR_clear_error();Fail(reason,@"Invalid CMS provisioning profile.");return nil;
    }
    char *bytes=nullptr;long length=BIO_get_mem_data(out.get(),&bytes);
    if(length<=0 || length>2*1024*1024){Fail(reason,@"Invalid profile payload.");return nil;}
    id plist=[NSPropertyListSerialization propertyListWithData:[NSData dataWithBytes:bytes length:(NSUInteger)length] options:NSPropertyListImmutable format:nullptr error:nullptr];
    if(![plist isKindOfClass:NSDictionary.class] || ![plist[@"ExpirationDate"] isKindOfClass:NSDate.class] ||
       [plist[@"ExpirationDate"] timeIntervalSinceNow]<=0 || ![plist[@"Entitlements"] isKindOfClass:NSDictionary.class] ||
       ![plist[@"DeveloperCertificates"] isKindOfClass:NSArray.class] || ![plist[@"TeamIdentifier"] isKindOfClass:NSArray.class] ||
       ![plist[@"TeamIdentifier"] count] || ![plist[@"TeamIdentifier"][0] isKindOfClass:NSString.class]){
        Fail(reason,@"Expired or invalid provisioning profile.");return nil;
    }
    return plist;
}
NSDictionary *SigningProfileInfo(NSData *data,NSString **reason) {
    std::lock_guard<std::mutex> guard(signingLock);return ReadProfile(data,reason);
}
static BOOL Allows(NSString *pattern,NSString *value) {
    if(![pattern isKindOfClass:NSString.class])return NO;
    if([pattern isEqualToString:value])return YES;
    return [pattern hasSuffix:@".*"] && [value hasPrefix:[pattern substringToIndex:pattern.length-1]] && value.length>pattern.length-1;
}
NSString *SignGeneratedIPA(NSURL *input,NSURL *output,NSData *p12,NSData *profile,NSString *password,NSString *expectedBundle) {
    std::lock_guard<std::mutex> guard(signingLock);
    NSString *reason=nil;NSData *cert=nil;
    if(!ReadP12(p12,password,&cert,&reason))return [@"FAIL: " stringByAppendingString:reason];
    NSDictionary *prov=ReadProfile(profile,&reason);
    if(!prov)return [@"FAIL: " stringByAppendingString:reason];
    if(![prov[@"DeveloperCertificates"] containsObject:cert])return @"FAIL: Certificate is not included in the provisioning profile.";
    BOOL allDevices=[prov[@"ProvisionsAllDevices"] isKindOfClass:NSNumber.class] && [prov[@"ProvisionsAllDevices"] boolValue];
    if(!([prov[@"ProvisionedDevices"] isKindOfClass:NSArray.class] && [prov[@"ProvisionedDevices"] count]) && !allDevices)return @"FAIL: Profile does not permit direct device distribution.";
    NSDictionary *allowed=prov[@"Entitlements"];
    NSString *team=prov[@"TeamIdentifier"][0],*pattern=allowed[@"application-identifier"];
    if(![pattern isKindOfClass:NSString.class] || !team.length || !expectedBundle.length)return @"FAIL: Missing profile application identifier.";
    NSString *prefix=[[pattern componentsSeparatedByString:@"."] firstObject];
    NSString *application=[NSString stringWithFormat:@"%@.%@",prefix,expectedBundle];
    if(!Allows(pattern,application))return @"FAIL: Bundle ID is not allowed by the profile.";
    if(allowed[@"com.apple.developer.team-identifier"] && ![allowed[@"com.apple.developer.team-identifier"] isEqual:team])return @"FAIL: Profile team mismatch.";
    NSMutableDictionary *entitlements=[@{@"application-identifier":application,@"com.apple.developer.team-identifier":team} mutableCopy];
    if([allowed[@"get-task-allow"] isKindOfClass:NSNumber.class])entitlements[@"get-task-allow"]=allowed[@"get-task-allow"];
    if([allowed[@"keychain-access-groups"] isKindOfClass:NSArray.class]){
        for(NSString *group in allowed[@"keychain-access-groups"])if(Allows(group,application)){entitlements[@"keychain-access-groups"]=@[application];break;}
    }
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *stage=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    if(![fm createDirectoryAtURL:stage withIntermediateDirectories:NO attributes:@{NSFileProtectionKey:NSFileProtectionComplete,NSFilePosixPermissions:@0700} error:nullptr])return @"FAIL: Cannot create secure signing workspace.";
    NSString *result=@"FAIL: Signing failed.";
    @try {
        do {
            if(!ExtractGeneratedIPA(input,stage,&reason)){result=[@"FAIL: " stringByAppendingString:reason ?: @"Cannot unpack IPA."];break;}
            NSURL *app=[stage URLByAppendingPathComponent:@"Payload/Demo.app" isDirectory:YES];
            NSDictionary *info=[NSDictionary dictionaryWithContentsOfURL:[app URLByAppendingPathComponent:@"Info.plist"]];
            if(![info[@"CFBundleIdentifier"] isEqual:expectedBundle] || ![info[@"CFBundleExecutable"] isEqual:@"Demo"]){result=@"FAIL: Generated IPA does not match the current project.";break;}
            if(![fm setAttributes:@{NSFilePosixPermissions:@0755} ofItemAtPath:[app URLByAppendingPathComponent:@"Demo"].path error:nullptr]){result=@"FAIL: Cannot set executable permissions.";break;}
            NSURL *p12URL=[stage URLByAppendingPathComponent:@"identity.p12"],*provURL=[stage URLByAppendingPathComponent:@"profile.mobileprovision"],*entURL=[stage URLByAppendingPathComponent:@"entitlements.plist"];
            NSData *ent=[NSPropertyListSerialization dataWithPropertyList:entitlements format:NSPropertyListXMLFormat_v1_0 options:0 error:nullptr];
            NSDataWritingOptions opts=NSDataWritingAtomic|NSDataWritingFileProtectionComplete;
            if(![p12 writeToURL:p12URL options:opts error:nullptr] || ![profile writeToURL:provURL options:opts error:nullptr] || ![ent writeToURL:entURL options:opts error:nullptr]){result=@"FAIL: Cannot prepare signing inputs.";break;}
            ZLog::SetLogLever(ZLog::E_NONE);
            ZSignAsset asset;
            if(!asset.Init("",p12URL.fileSystemRepresentation,provURL.fileSystemRepresentation,entURL.fileSystemRepresentation,password.UTF8String ?: "",false,true,false)){result=@"FAIL: zsign could not load the signing identity.";break;}
            ZBundle bundle;std::vector<std::string> empty;
            if(!bundle.SignFolder(&asset,app.fileSystemRepresentation,"","","",empty,empty,true,false,false,false)){result=@"FAIL: zsign could not sign the generated app.";break;}
            if(![fm fileExistsAtPath:[app URLByAppendingPathComponent:@"_CodeSignature/CodeResources"].path] || ![fm fileExistsAtPath:[app URLByAppendingPathComponent:@"embedded.mobileprovision"].path]){result=@"FAIL: Missing signed bundle files.";break;}
            NSMutableDictionary *entries=[NSMutableDictionary dictionary];__block BOOL ok=YES;
            NSDirectoryEnumerator *enumerator=[fm enumeratorAtURL:app includingPropertiesForKeys:@[NSURLIsRegularFileKey,NSURLIsDirectoryKey,NSURLIsSymbolicLinkKey] options:0 errorHandler:^BOOL(NSURL *u,NSError *e){ok=NO;return NO;}];
            for(NSURL *file in enumerator){
                NSNumber *regular=nil,*directory=nil,*link=nil;
                [file getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nullptr];[file getResourceValue:&directory forKey:NSURLIsDirectoryKey error:nullptr];[file getResourceValue:&link forKey:NSURLIsSymbolicLinkKey error:nullptr];
                if(link.boolValue || (!regular.boolValue && !directory.boolValue)){ok=NO;break;}if(directory.boolValue)continue;
                NSString *relative=[file.path substringFromIndex:app.path.length+1];
                NSData *data=[NSData dataWithContentsOfURL:file options:NSDataReadingMappedIfSafe error:nullptr];
                if(!data){ok=NO;break;}entries[[@"Payload/Demo.app/" stringByAppendingString:relative]]=data;
            }
            if(!ok || !WriteProjectZIP(output,entries,nullptr)){result=@"FAIL: Cannot package signed IPA.";break;}
            result=@"PASS: Signed IPA created. iOS must still validate the profile, device and certificate.";
        }while(false);
    } @finally {
        [fm removeItemAtURL:stage error:nullptr];
    }
    return result;
}
