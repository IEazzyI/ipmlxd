#import <Foundation/Foundation.h>
#include <string.h>
extern NSURL *InstallSDKArchive(NSURL *, NSURL *, NSString **);
BOOL SDKIsValid(NSURL *url) {
    return [NSFileManager.defaultManager fileExistsAtPath:[url.path stringByAppendingPathComponent:@"usr/include/marker.h"]];
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 4) return 2;
        NSURL *archive = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
        NSURL *root = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]] isDirectory:YES];
        NSString *reason = nil;
        NSURL *sdk = InstallSDKArchive(archive, root, &reason);
        BOOL expect = strcmp(argv[3], "pass") == 0;
        NSLog(@"archive result: %@ (%@)", sdk ? @"PASS" : @"FAIL", reason ?: @"none");
        if ((sdk != nil) != expect) return 1;
        if (sdk) {
            NSData *marker = [NSData dataWithContentsOfURL:[sdk URLByAppendingPathComponent:@"usr/include/marker.h"]];
            NSString *value = [[NSString alloc] initWithData:marker encoding:NSUTF8StringEncoding];
            if (![value isEqualToString:@"hello"]) return 1;
            NSURL *alias = [sdk URLByAppendingPathComponent:@"usr/include/alias.h"];
            if ([NSFileManager.defaultManager fileExistsAtPath:alias.path]) {
                NSData *other = [NSData dataWithContentsOfURL:alias];
                if (![marker isEqualToData:other]) return 1;
            }
        }
        return 0;
    }
}

// SDK-only test does not link the project builder.
BOOL ProjectSettingsValid(NSDictionary *) { return NO; }
BOOL ProjectFileNameValid(NSString *) { return NO; }

NSDictionary *DefaultProjectSettings(void) { return @{}; }
