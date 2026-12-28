#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
python3 - "$TMP" <<'PY'
import sys, pathlib, struct, zlib, base64, json, zipfile
root=pathlib.Path(sys.argv[1])
def chunk(t,d):
    return struct.pack(">I",len(d))+t+d+struct.pack(">I",zlib.crc32(t+d))
icons={}
for name,n in [('AppIcon60x60@2x.png',120),('AppIcon60x60@3x.png',180),('AppIcon76x76@2x.png',152),('AppIcon83.5x83.5@2x.png',167)]:
    png=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',n,n,8,2,0,0,0))+chunk(b'IDAT',zlib.compress((b'\0'+b'\x11\x77\xcc'*n)*n))+chunk(b'IEND',b'')
    icons[name]=base64.b64encode(png).decode()
(root/'icons.json').write_text(json.dumps(icons))
with zipfile.ZipFile(root/'unsafe.zip','w') as z:
    z.writestr('../outside.m','unsafe')
pbx = r'''// !$*UTF8*$!
{
 archiveVersion = 1;
 objectVersion = 56;
 objects = {
   ROOT = { isa = PBXProject; mainGroup = GROUP; targets = (TARGET); buildConfigurationList = PROJLIST; };
   GROUP = { isa = PBXGroup; sourceTree = "<group>"; children = (APPGROUP); };
   APPGROUP = { isa = PBXGroup; sourceTree = "<group>"; path = Sample; children = (MAIN,HELPER,HEADER); };
   MAIN = { isa = PBXFileReference; path = main.m; sourceTree = "<group>"; };
   HELPER = { isa = PBXFileReference; path = Helper.m; sourceTree = "<group>"; };
   HEADER = { isa = PBXFileReference; path = Helper.h; sourceTree = "<group>"; };
   MAINBUILD = { isa = PBXBuildFile; fileRef = MAIN; };
   HELPBUILD = { isa = PBXBuildFile; fileRef = HELPER; };
   PHASE = { isa = PBXSourcesBuildPhase; files = (MAINBUILD, HELPBUILD); };
   TARGET = { isa = PBXNativeTarget; productType = "com.apple.product-type.application"; name = Sample; buildPhases = (PHASE); buildConfigurationList = TARGETLIST; };
   PROJLIST = { isa = XCConfigurationList; defaultConfigurationName = Release; buildConfigurations = (PROJCONF); };
   PROJCONF = { isa = XCBuildConfiguration; name = Release; buildSettings = { SDKROOT = iphoneos; }; };
   TARGETLIST = { isa = XCConfigurationList; defaultConfigurationName = Release; buildConfigurations = (TARGETCONF); };
   TARGETCONF = { isa = XCBuildConfiguration; name = Release; buildSettings = { PRODUCT_NAME = "$(TARGET_NAME)"; PRODUCT_BUNDLE_IDENTIFIER = com.example.xcode; MARKETING_VERSION = 2.0; CURRENT_PROJECT_VERSION = 7; }; };
 };
 rootObject = ROOT;
}
'''
for filename,unsupported in [('xcode.zip',False),('swift.zip',True)]:
    with zipfile.ZipFile(root/filename,'w',compression=zipfile.ZIP_DEFLATED) as z:
        z.writestr('Sample/Sample.xcodeproj/project.pbxproj',pbx.replace('path = Helper.m;', 'path = Helper.swift;') if unsupported else pbx)
        z.writestr('Sample/Sample/main.m','#import "Helper.h"\nint main(void){return helper();}')
        z.writestr('Sample/Sample/Helper.h','int helper(void);')
        z.writestr('Sample/Sample/'+('Helper.swift' if unsupported else 'Helper.m'),'int helper(void){return 0;}')
# Two iOS apps, a namespaced image, a named color and a localized storyboard.
project=pbx.replace('targets = (TARGET)', 'targets = (TARGET,OTHER)').replace('children = (MAIN,HELPER,HEADER)', 'children = (MAIN,CATALOG,BOARD)').replace('path = main.m;', 'path = App.swift;').replace('files = (MAINBUILD, HELPBUILD)', 'files = (MAINBUILD)').replace('buildPhases = (PHASE)', 'buildPhases = (PHASE,RES)').replace('PRODUCT_NAME =', 'INFOPLIST_KEY_UIMainStoryboardFile = Main; PRODUCT_NAME =')
project=project.replace('   PROJLIST =', """   OTHER = { isa = PBXNativeTarget; name = Alternate; productType = "com.apple.product-type.application"; buildPhases = (PHASE); };
   CATALOG = { isa = PBXFileReference; path = Assets.xcassets; sourceTree = "<group>"; };
   BOARD = { isa = PBXFileReference; path = Base.lproj/Main.storyboard; sourceTree = "<group>"; };
   ASSET = { isa = PBXBuildFile; fileRef = CATALOG; };
   UI = { isa = PBXBuildFile; fileRef = BOARD; };
   RES = { isa = PBXResourcesBuildPhase; files = (ASSET,UI); };
   PROJLIST =""")
with zipfile.ZipFile(root/'targets.zip','w',compression=zipfile.ZIP_DEFLATED) as z:
    z.writestr('Demo/Demo.xcodeproj/project.pbxproj',project)
    base='Demo/Sample/'
    z.writestr(base+'App.swift','import SwiftUI\nlet paint = Color("bubbles-background")')
    z.writestr(base+'Base.lproj/Main.storyboardc/Info.plist','mock')
    z.writestr(base+'Base.lproj/Main.storyboardc/Scene.nib','mock')
    base+='Assets.xcassets/'
    z.writestr(base+'cup.symbolset/Contents.json',json.dumps({'symbols':[{'filename':'cup.svg','idiom':'universal'}]}))
    z.writestr(base+'cup.symbolset/cup.svg','<svg><g id="Regular-M" transform="translate(50 30)"><path d="M1 1h10v10l-5 8c-3 0 -5 -5 -5 -8Z"/></g></svg>')
    z.writestr(base+'ingredient/Contents.json',json.dumps({'properties':{'provides-namespace':True}}))
    z.writestr(base+'ingredient/fruit.imageset/Contents.json',json.dumps({'images':[{'filename':'fruit@2x.png','idiom':'universal','scale':'2x'}]}))
    z.writestr(base+'ingredient/fruit.imageset/fruit@2x.png',png)
    z.writestr(base+'bubbles-background.colorset/Contents.json',json.dumps({'colors':[{'color':{'color-space':'srgb','components':dict(red='0.1',blue='0.3',green='0.4')}}]}))
with zipfile.ZipFile(root/'targets.zip') as z:
    z.extractall(root/'folder')
with zipfile.ZipFile(root/'story.zip','w') as z:
    modified=project.replace('MAIN,CATALOG,BOARD','MAIN,CATALOG,BOARD,DELEGATE').replace('files = (MAINBUILD);','files = (MAINBUILD,DBUILD);').replace('   BOARD =', """   DELEGATE = { isa = PBXFileReference; path = SceneDelegate.swift; sourceTree = "<group>"; };
   DBUILD = { isa = PBXBuildFile; fileRef = DELEGATE; };
   BOARD =""")
    z.writestr('Demo/Demo.xcodeproj/project.pbxproj',modified)
    z.writestr('Demo/Sample/SceneDelegate.swift',"""import UIKit
final class DemoTransition: UIStoryboardSegue { override func perform() { source.show(destination, sender: self) } }
class SceneDelegate: UIResponder, UIWindowSceneDelegate {
 var window: UIWindow?
 func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {}
}
""")
    z.writestr('Demo/Sample/App.swift','import UIKit\n@MainActor func show() -> UIViewController? { UIStoryboard(name: "Main", bundle: nil).instantiateInitialViewController() }')
    z.writestr('Demo/Sample/Base.lproj/Main.storyboard',"""<document initialViewController="tabs"><scenes>
    <scene><objects><tabBarController id="tabs"><connections><segue destination="nav" kind="relationship" relationship="viewControllers"/></connections></tabBarController></objects></scene>
    <scene><objects><navigationController id="nav"><tabBarItem title="Test"/><connections><segue destination="scene" kind="relationship" relationship="rootViewController"/></connections></navigationController></objects></scene>
    <scene><objects><viewController id="scene" storyboardIdentifier="home"><view key="view" id="root">
    <rect key="frame" x="0" y="0" width="390" height="844"/><subviews>
    <stackView axis="vertical" distribution="fillEqually" alignment="center" spacing="12" translatesAutoresizingMaskIntoConstraints="NO" id="stack">
    <subviews><label id="text" text="A &amp; B" horizontalHuggingPriority="251"><fontDescription type="boldSystem" pointSize="17"/></label>
    <button id="b"><state key="normal" title="Next"/><connections><segue kind="show" destination="detail" identifier="next"/></connections></button></subviews>
    <constraints><constraint firstAttribute="width" constant="200" id="w" priority="750"><variation key="widthClass=regular" constant="360"/></constraint></constraints>
    </stackView></subviews>
    <viewLayoutGuide key="safeArea" id="safe"/>
    <constraints><constraint firstItem="stack" firstAttribute="top" secondItem="safe" secondAttribute="top" constant="20" id="pad"/>
    <constraint firstItem="stack" firstAttribute="centerX" secondItem="root" secondAttribute="centerXWithinMargins"/></constraints>
    <variation key="heightClass=compact"><mask key="subviews"><exclude reference="text"/></mask><mask key="constraints"><exclude reference="pad"/></mask></variation>
    </view><navigationItem title="Main"/></viewController></objects></scene>
    <scene><objects><viewController id="detail" storyboardIdentifier="detail"><view key="view" id="v">
    <subviews><scrollView id="scroll"><viewLayoutGuide key="contentLayoutGuide" id="content"/><viewLayoutGuide key="frameLayoutGuide" id="frame"/>
    <constraints><constraint firstItem="content" firstAttribute="width" secondItem="frame" secondAttribute="width"/></constraints></scrollView>
    <segmentedControl id="switch"><segments><segment title="A"/><segment title="B"/></segments></segmentedControl>
    <collectionView id="grid"><cells><collectionViewCell id="c" reuseIdentifier="Card"><view key="contentView" id="cardBody"><subviews>
    <label text="Card" id="cardLabel"/></subviews></view></collectionViewCell></cells></collectionView>
    <tableView id="table" style="insetGrouped"><prototypes><tableViewCell id="proto" reuseIdentifier="Row">
    <tableViewCellContentView id="body"><subviews><label id="title" text="Row"/><switch id="enabled"/></subviews>
    <constraints><constraint firstItem="title" firstAttribute="leading" secondItem="body" secondAttribute="leading" constant="8"/></constraints>
    </tableViewCellContentView></tableViewCell></prototypes></tableView>
    <tableView id="fixed" dataMode="static"><sections><tableViewSection headerTitle="Options"><cells>
    <tableViewCell id="one"><tableViewCellContentView><subviews><label text="Static"/></subviews></tableViewCellContentView></tableViewCell>
    </cells></tableViewSection></sections></tableView>
    <button id="custom"><connections><segue kind="custom" customClass="DemoTransition" destination="scene"/></connections></button></subviews></view></viewController></objects></scene>
    </scenes></document>""")
for invalid in [False,True]:
    with zipfile.ZipFile(root/('bad-module.zip' if invalid else 'modules.zip'),'w') as z:
        z.writestr('Example/Package.swift','// fixture')
        z.writestr('Example/Sources/First/A.swift','public let answer=42')
        z.writestr('Example/Sources/Second/B.swift','import First')
        z.writestr('Example/Sources/First/en.lproj/Localizable.strings','hi')
        if invalid: z.writestr('Example/Sources/Second/main.swift','print(answer)')
with zipfile.ZipFile(root/'catalog.zip','w') as z:
    z.writestr('App.swift','import SwiftUI\nstruct Sample: View { var body: some View { Color.backgroundSelected.background(.backgroundApp) } }\n#Preview { Sample() }')
    for name,space in [('BackgroundApp','display-p3'),('BackgroundSelected','srgb')]:
        color={'color-space':space,'components':dict(red='0.055',green='0.043',blue='0.125',alpha='1.000')}
        z.writestr('Assets.xcassets/'+name+'.colorset/Contents.json',json.dumps({'colors':[{'color':color}]}))
with zipfile.ZipFile(root/'mixed.zip','w') as z:
    for path in ['App.swift','Bridge.m','Bridge.mm','Bridge.hpp','Bridging.h']:
        z.writestr(path,'// source')
PY
xcrun --sdk macosx clang++ -std=c++17 -fno-exceptions Tests/LocalManifest.cpp -o "$TMP/test-manifest"
"$TMP/test-manifest"
bash Tests/make-xcfixture.sh "$TMP/StaticTest.zip"
xcrun --sdk macosx clang++ -std=c++17 -fobjc-arc -framework Foundation -framework CoreGraphics -framework ImageIO -lz Sources/AppBuilder.mm Sources/SDKArchive.mm Tests/ProjectBuilderTest.mm -o "$TMP/test-builder"
"$TMP/test-builder" "$TMP"
xcrun --sdk iphoneos swiftc -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -target arm64-apple-ios17.0 -typecheck "$TMP/catalog.swift" "$TMP/sample.swift" "$TMP/board.swift" "$TMP/board-client.swift" "$TMP/scene.swift"
# Link a real arm64 iOS client against the slice staged by the importer.
printf '%s\n' 'import Answer' 'print(ipm_answer())' > "$TMP/client.swift"
xcrun --sdk iphoneos swiftc -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" \
    -target arm64-apple-ios17.0 -I "$TMP/Answer" "$TMP/client.swift" "$TMP/Answer.a" -o "$TMP/ios-client"
xcrun lipo "$TMP/ios-client" -verify_arch arm64
printf '%s\n' 'import LiveAnswer' 'print(ipm_answer())' > "$TMP/dynamic.swift"
xcrun --sdk iphoneos swiftc -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" \
    -target arm64-apple-ios17.0 -I "$TMP/LiveAnswer" "$TMP/dynamic.swift" "$TMP/LiveAnswer.dylib" \
    -Xlinker -rpath -Xlinker '@executable_path/Frameworks' -o "$TMP/dynamic-client"
xcrun otool -L "$TMP/dynamic-client" | grep '@rpath/LiveAnswer.framework/LiveAnswer'
python3 - "$TMP/Embedded.zip" <<'CHECK'
import zipfile,sys
with zipfile.ZipFile(sys.argv[1]) as z:
    prefix="Payload/Demo.app/Frameworks/LiveAnswer.framework/"
    assert set(z.namelist())=={prefix+x for x in ["LiveAnswer","Info.plist","en.lproj/Test.strings"]}
    assert z.getinfo(prefix+"LiveAnswer").external_attr>>16 & 0o111
CHECK
python3 - "$TMP" <<'PY'
import sys, zipfile, plistlib, pathlib, json, base64
root=pathlib.Path(sys.argv[1])
icons=json.loads((root/'icons.json').read_text())
with zipfile.ZipFile(root/'Demo-unsigned.ipa') as z:
    assert z.testzip() is None
    prefix='Payload/Demo.app/'
    assert set(z.namelist()) == {prefix+n for n in ['Demo','Info.plist','hello.txt',*icons]}
    p = plistlib.loads(z.read(prefix+'Info.plist'))
    assert p['CFBundleIdentifier'] == 'com.ipmlxd.multitest'
    assert p['CFBundleDisplayName'] == 'Multi Test'
    assert p['CFBundleShortVersionString'] == '2.3'
    assert p['CFBundleVersion'] == '9'
    assert p['CFBundleIcons']['CFBundlePrimaryIcon']['CFBundleIconFiles']==['AppIcon60x60']
    assert p['CFBundleIcons~ipad']['CFBundlePrimaryIcon']['CFBundleIconFiles']==['AppIcon60x60','AppIcon76x76','AppIcon83.5x83.5']
    assert z.getinfo(prefix+'Demo').external_attr >> 16 & 0o111
    assert z.read(prefix+'hello.txt')==b'hello resource'
    for name,data in icons.items():
        assert z.read(prefix+name)==base64.b64decode(data)
with zipfile.ZipFile(root/'Roundtrip.zip') as z:
    assert z.testzip() is None
    assert set(z.namelist())=={'main.m','Helper.h','Helper.m','project.json'}
print('PASS: project ZIP roundtrip, path rejection, multi-file staging, custom icons and IPA metadata (mock compiler/linker)')
PY
