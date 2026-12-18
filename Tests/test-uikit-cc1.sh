#!/usr/bin/env bash
set -euo pipefail
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
CLANG="$(xcrun --sdk iphoneos --find clang)"
RESOURCE="$("$CLANG" -print-resource-dir)"
cat > "$TMP/main.m" <<'EOF'
#import <UIKit/UIKit.h>
#ifndef __GNUC__
#error Darwin SDK requires GNU compatibility macros
#endif
@interface TestDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation TestDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.systemBackgroundColor;
    UILabel *label = [UILabel new];
    label.text = @"Built on iPhone!";
    [vc.view addSubview:label];
    self.window.rootViewController = vc;
    [self.window makeKeyAndVisible];
    return YES;
}
@end
int main(int argc, char **argv) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(TestDelegate.class)); }
}
EOF
# Mirror the embedded cc1 options, using the runner's compiler and official SDK.
"$CLANG" -cc1 -triple arm64-apple-ios16.0 -emit-obj -x objective-c -std=gnu17 \
  -O0 -mrelocation-model pic -pic-level 2 -ferror-limit 20 \
  -fobjc-runtime=ios-16.0.0 -fobjc-arc -fblocks -fgnuc-version=4.2.1 \
  -target-abi darwinpcs -target-cpu apple-a7 -fobjc-exceptions -fexceptions \
  -fencode-extended-block-signature -isysroot "$SDK" -resource-dir "$RESOURCE" \
  -internal-isystem "$RESOURCE/include" -internal-externc-isystem "$SDK/usr/include" \
  -iframework "$SDK/System/Library/Frameworks" -nostdsysteminc -nobuiltininc \
  -o "$TMP/main.o" "$TMP/main.m"
xcrun lipo "$TMP/main.o" -verify_arch arm64
file "$TMP/main.o"
echo "PASS: UIKit headers and ARM64 object (host Apple Clang / official SDK)"

# Syntax-only check with real UIKit, ARC, blocks, properties and local headers.
cat > "$TMP/Helper.h" <<'EOF'
#import <Foundation/Foundation.h>
@interface Helper : NSObject
@property(nonatomic,copy) NSString *name;
- (NSString *)apply:(NSString *(^)(NSString *))block;
@end
EOF
cat > "$TMP/Helper.m" <<'EOF'
#import "Helper.h"
@implementation Helper
- (NSString *)apply:(NSString *(^)(NSString *))block { return block(self.name); }
@end
EOF
CHECK=(-cc1 -triple arm64-apple-ios16.0 -fsyntax-only -x objective-c -std=gnu17 -fobjc-runtime=ios-16.0.0 -fobjc-arc -fblocks -fgnuc-version=4.2.1 -target-abi darwinpcs -target-cpu apple-a7 -fobjc-exceptions -fexceptions -fencode-extended-block-signature -isysroot "$SDK" -resource-dir "$RESOURCE" -internal-isystem "$RESOURCE/include" -internal-externc-isystem "$SDK/usr/include" -iframework "$SDK/System/Library/Frameworks" -nostdsysteminc -nobuiltininc -Wall -Wextra)
"$CLANG" "${CHECK[@]}" "$TMP/Helper.m"
printf 'int broken(void) { return missing_identifier; }\n' > "$TMP/broken.m"
if "$CLANG" "${CHECK[@]}" "$TMP/broken.m" > "$TMP/diagnostics.txt" 2>&1; then
  echo "FAIL: invalid Objective-C accepted"; exit 1
fi
grep -q 'error:' "$TMP/diagnostics.txt"
test ! -e "$TMP/Helper.o"
echo "PASS: Objective-C semantic checking and invalid source rejection (host Apple Clang)"

# Objective-C++ compatibility with device SDK libc++ headers and ARC.
cat > "$TMP/bridge.mm" <<'EOF'
#import <Foundation/Foundation.h>
#if __has_include(<vector>)
#include <vector>
int bridge(void) { std::vector<int> values{1, 2, 3}; NSString *s = @"hello"; return (int)values.size() + (int)s.length; }
#else
int bridge(void) { auto value = 3; NSString *s = @"hello"; return value + (int)s.length; }
#endif
EOF
"$CLANG" -cc1 -triple arm64-apple-ios16.0 -fsyntax-only -x objective-c++ -std=c++17 -fobjc-runtime=ios-16.0.0 -fobjc-arc -fblocks -fgnuc-version=4.2.1 -target-abi darwinpcs -target-cpu apple-a7 -fobjc-exceptions -fexceptions -fcxx-exceptions -fencode-extended-block-signature -isysroot "$SDK" -resource-dir "$RESOURCE" -internal-isystem "$SDK/usr/include/c++/v1" -internal-isystem "$RESOURCE/include" -internal-externc-isystem "$SDK/usr/include" -iframework "$SDK/System/Library/Frameworks" -nostdsysteminc -nobuiltininc "$TMP/bridge.mm"
if [ -f "$SDK/usr/include/c++/v1/vector" ]; then echo "PASS: Objective-C++17 with ARC and SDK libc++ (host Apple Clang)"; else echo "PASS: Objective-C++17 with ARC; standalone SDK libc++ headers absent"; fi

# User warnings must fail under -Werror, while SDK framework headers are system headers.
printf '#warning WARNINGS_TEST\nint value(void) { return 1; }\n' > "$TMP/warning.m"
if "$CLANG" "${CHECK[@]}" -Wno-system-headers -Werror "$TMP/warning.m" > "$TMP/warnings.txt" 2>&1; then
  echo "FAIL: -Werror accepted a user warning"; exit 1
fi
grep -q 'error:.*WARNINGS_TEST' "$TMP/warnings.txt"
echo "PASS: user warning is fatal under -Werror (host Apple Clang)"
printf 'template<typename T> concept Number = requires(T a) { a + a; };\nstatic_assert(Number<int>);\n' > "$TMP/standard.mm"
"$CLANG" -cc1 -triple arm64-apple-ios16.0 -fsyntax-only -x objective-c++ -std=c++20 "$TMP/standard.mm"
echo "PASS: Objective-C++20 concepts (host Apple Clang)"
