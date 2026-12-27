#!/usr/bin/env bash
set -euo pipefail
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
printf '%s\n' 'int ipm_answer(void) {return 42;}' > "$temp/answer.c"
xcrun --sdk iphoneos clang -target arm64-apple-ios17.0 -c "$temp/answer.c" -o "$temp/answer.o"
xcrun --sdk iphoneos libtool -static -o "$temp/libAnswer.a" "$temp/answer.o"
python3 - "$temp/libAnswer.a" "$1" <<'PY'
import sys,zipfile,plistlib
entry = dict(LibraryIdentifier='ios-arm64',SupportedPlatform='ios',SupportedArchitectures=['arm64'],LibraryPath='libAnswer.a',HeadersPath='Headers')
with zipfile.ZipFile(sys.argv[2],'w') as z:
    z.writestr('Package.swift','''// swift-tools-version: 5.9
import PackageDescription
let path = "Vendor/" + "Answer.xcframework"
let native: [Target] = [.binaryTarget(name: "Answer", path: path)]
let wrappers: [Target] = [.target(name: "Bridge", dependencies: ["Answer"], swiftSettings: [.define("LOCAL_TEST")])]
let package = Package(name: "Sample", targets: native + wrappers)
''')
    z.writestr('Sources/Bridge/Value.swift','''import Answer
#if LOCAL_TEST && SWIFT_PACKAGE
public func result() -> Int32 { ipm_answer() }
#else
#error("Missing compile flags")
#endif
''')
    z.writestr('Vendor/Answer.xcframework/Info.plist',plistlib.dumps(dict(XCFrameworkFormatVersion='1.0',AvailableLibraries=[dict(entry,SupportedPlatformVariant='simulator',LibraryIdentifier='ios-arm64-simulator'),entry])))
    z.write(sys.argv[1],'Vendor/Answer.xcframework/ios-arm64/libAnswer.a')
    z.writestr('Vendor/Answer.xcframework/ios-arm64/Headers/Answer.h','int ipm_answer(void);')
PY
python3 - "$1" <<'PYTHON'
import sys,zipfile,pathlib
with zipfile.ZipFile(pathlib.Path(sys.argv[1]).with_name("ToolsTest.zip"),"w") as z:
    z.writestr("Package.swift", """// swift-tools-version: 6.0
import PackageDescription
import CompilerPluginSupport
let package = Package(name: "Tools", products: [.library(name: "Library", targets: ["Library"])],
    dependencies: [.package(url: "https://github.com/swiftlang/swift-syntax.git", from: "600.0.0")],
    targets: [
        .macro(name: "Host", dependencies: [.product(name: "SwiftSyntaxMacros", package: "swift-syntax"),.product(name: "SwiftCompilerPlugin", package: "swift-syntax")]),
        .plugin(name: "Generate", capability: .buildTool()),
        .target(name: "Library", dependencies: ["Host"], plugins: [.plugin(name: "Generate")])
    ])
""")
    z.writestr("Sources/Host/Host.swift", """import SwiftCompilerPlugin
import SwiftSyntax
import SwiftSyntaxMacros
public struct AnswerMacro: ExpressionMacro {
    public static func expansion(of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext) throws -> ExprSyntax {
        return "42"
    }
}
@main struct Host: CompilerPlugin {
    let providingMacros: [Macro.Type] = [AnswerMacro.self]
}
""")
    z.writestr("Plugins/Generate/Plugin.swift", """import Foundation
import PackagePlugin
@main struct Generate: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        let input = context.package.directoryURL.appending(path: "Templates/Value.txt")
        let output = context.pluginWorkDirectoryURL.appending(path: "Generated.swift")
        return [.buildCommand(executable: URL(fileURLWithPath: "/bin/cp"),
            arguments: [input.path, output.path], inputFiles: [input], outputFiles: [output])]
    }
}
""")
    z.writestr("Templates/Value.txt", "public func generated() -> Int { #answer() }")
    z.writestr("Sources/Library/Macro.swift", '@freestanding(expression) public macro answer() -> Int = #externalMacro(module: "Host", type: "AnswerMacro")')
PYTHON
