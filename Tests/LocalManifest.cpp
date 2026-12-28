#include "../Sources/AppleSlice.hpp"
#include "../Sources/LocalManifest.hpp"
#include <cassert>
#include "../Sources/SwiftPreviews.hpp"
using namespace localpm;
int main(){
    std::vector<Target> items;
    assert(Reader().parse(R"(/* .target(name:"Fake") */ let package = Package(name:"A",
        products:[.library(name:"Lib",targets:["Lib"])],targets:[
        .target(name:"Lib",dependencies:[.target(name:"Core")],path:"Code/L",exclude:["Skip"],sources:["Good","Skip"]),
        .target(name:"Core"),.testTarget(name:"Tests"),]))",items));
    assert(items.size()==2 && items[1].path=="Sources/Core" && items[0].path=="Code/L");
    assert(items[0].include("Good/A.swift",true));
    assert(!items[0].include("Skip/B.swift",true));
    assert(!items[0].include("Good2/A.swift",true));
    assert(items[0].include("en.lproj/x.txt",false));
    for(auto s:{"Package(targets:dynamic)","Package(targets:[.plugin(name:\"X\")])",
        "Package(targets:[.target(name:\"X\",path:\"../X\")])","Package(targets:[.target(name:\"X\",exclude:files)])",
        "Package(targets:[.target(name:\"X\")]", "/* incomplete"}){
        items.clear();assert(!Reader().parse(s,items));
    }
    Reader reader;
    items.clear();
    assert(reader.parse(R"(Package(dependencies:[.package(url:"https://github.com/A/B.git",from:"1.0.0"),.package(url:"https://github.com/C/D",exact:"1.0.0")],targets:[.target(name:"App")]))",items));
    assert(reader.needs.size()==2 && reader.needs[0].repo=="a/b");
    auto tags=[](const Requirement &){return std::vector<Candidate>{{{1,0,0},"a","1.0.0"},{{1,2,0},"b","1.2.0"},{{2,0,0},"c","2.0.0"}};};
    auto load=[](const string &repo,const Candidate &,Needs &n){
        if(repo=="c/d")n.push_back({"a/b","exact","1.0.0"});
        return true;
    };
    Picks picks;int budget=16;
    assert(solve(reader.needs,picks,budget,tags,load));
    assert(picks.size()==2 && picks["a/b"].sha=="a" && budget==12);
    picks.clear();reader.needs.push_back({"a/b","exact","2.0.0"});
    assert(!solve(reader.needs,picks,budget,tags,load) && picks.empty());
    Version v;
    for(auto bad:{"1.0","1.0.0-beta.01","1.0.00","1000000000.0.0"})assert(!version(bad,v));
    assert(!Reader().parse(R"(Package(dependencies:[.package(url:"https://github.com/../x",from:"1.0.0")],targets:[.target(name:"X")]))",items));
    Reader extended;
    items.clear();
    assert(extended.parse(R"(Package(dependencies:[
        .package(url:"https://gitlab.com/Group/Sub/L.git",branch:"feature/foo"),
        .package(url:"https://github.com/a/b",revision:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
        .package(url:"https://github.com/a/c","1.0.0-beta.2"..<"1.1.0"),
        .package(url:"https://github.com/a/d","1.0.0"..."2.0.0"),
        .package(url:"https://github.com/a/e",.upToNextMinor(from:"1.0.1")),
        .package(url:"https://github.com/a/f",.exact("1.0.1-rc.2"))
    ],targets:[.target(name:"Root")]))",items));
    auto &n=extended.needs;
    assert(n.size()==6 && n[0].repo=="gitlab.com:Group/Sub/L");
    assert(n[0].accepts({{},"x","feature/foo","branch"}));
    assert(!n[0].accepts({{},"x","feature/bar","branch"}));
    assert(n[1].accepts({{},n[1].value,n[1].value,"revision"}));
    auto candidate=[](Str text){Candidate c;assert(version(text,c.v));return c;};
    assert(n[2].accepts(candidate("1.0.0-beta.10")) && !n[2].accepts(candidate("1.0.0-beta.1")));
    assert(!n[2].accepts(candidate("1.1.0")) && n[3].accepts(candidate("2.0.0")));
    assert(!n[3].accepts(candidate("1.1.0-preview.1")));
    assert(n[4].accepts(candidate("1.0.9")) && !n[4].accepts(candidate("1.1.0")));
    assert(n[5].accepts(candidate("1.0.1-rc.2+build.7")));
    assert(!n[5].accepts(candidate("1.0.1")));
    for(auto ref:{"../x","a b","a?b","a#b",""})assert(!(Requirement{"a/b","branch",ref}.valid()));
    assert(!(Requirement{"a/b","revision","abc"}.valid()));
    assert(!(Requirement{"a/b","open","2.0.0:1.0.0"}.valid()));
    assert(!Reader().parse(R"(Package(dependencies:[.package(url:"https://gitlab.com.bad/a/x",from:"1.0.0")],targets:[.target(name:"X")]))",items));
    items.clear();
    assert(Reader().parse(R"(import PackageDescription
        let path = "Vendor/" + "Answer.xcframework"
        let native: [Target] = [.binaryTarget(name: "Answer", path: path)]
        #if os(iOS)
        let wrappers: [Target] = [.target(name: "Bridge", dependencies: ["Answer"], swiftSettings: [.define("LOCAL_TEST")])]
        #else
        let wrappers: [Target] = []
        #endif
        let package = Package(name: "Sample", targets: native + wrappers))",items));
    assert(items.size()==2 && items[0].binary && items[0].path=="Vendor/Answer.xcframework" && items[1].defines[0]=="LOCAL_TEST");
    assert(!Reader().parse(R"(Package(targets:[.binaryTarget(name:"Bad",path:"../bad.xcframework")]))",items));
    assert(!Reader().parse(R"(Package(targets:[.target(name:"T",swiftSettings:[.unsafeFlags(["-foo"])])]))",items));
    items.clear();
    Str manifest="Package(targets:[";
    for(int j=0;j<48;j++)manifest+=".target(name:\"M"+std::to_string(j)+"\"),";
    assert(Reader().parse(manifest+"])",items) && items.size()==48);
    CopyCommand command;
    string tool=R"PM(import Foundation
import PackagePlugin
@main struct Generate: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        let input = context.package.directoryURL.appending(path: "Templates/Value.txt")
        let output = context.pluginWorkDirectoryURL.appending(path: "Generated.swift")
        return [.buildCommand(executable: URL(fileURLWithPath: "/bin/cp"),
            arguments: [input.path, output.path], inputFiles: [input], outputFiles: [output])]
    }
}
)PM";
    assert(CopyPlugin().run(tool,command) && command.output=="Generated.swift");
    auto chained=tool;
    auto location=chained.find("let input =");
    chained.replace(location,chained.find("let output",location)-location,
        R"(let folder: URL = context.package.directoryURL.appending(path: "Templates")
           let input = folder.appendingPathComponent("Value.txt")
           )");
    assert(CopyPlugin().run(chained,command) && command.input=="Templates/Value.txt");
    auto other=tool;other.replace(other.find("/bin/cp"),7,"/bin/sh");
    assert(!CopyPlugin().run(other,command));
    tool.replace(tool.find("Templates/"),10,"../");
    assert(!CopyPlugin().run(tool,command));
    Reader plugins;items.clear();
    assert(plugins.parse(R"(Package(targets:[.target(name:"Module",plugins:[.plugin(name:"Generate")]),.plugin(name:"Generate",capability:.buildTool())]))",items));
    assert(items.size()==1 && plugins.tools.at(items[0].plugins[0])=="Plugins/Generate");
    Reader macros;items.clear();
    assert(macros.parse(R"PM(// swift-tools-version: 6.0
import PackageDescription
import CompilerPluginSupport
let package = Package(name: "Tools", products: [.library(name: "Library", targets: ["Library"])],
    dependencies: [.package(url: "https://github.com/swiftlang/swift-syntax.git", from: "600.0.0")],
    targets: [
        .macro(name: "Host", dependencies: [.product(name: "SwiftSyntaxMacros", package: "swift-syntax"),.product(name: "SwiftCompilerPlugin", package: "swift-syntax")]),
        .plugin(name: "Generate", capability: .buildTool()),
        .target(name: "Library", dependencies: ["Host"], plugins: [.plugin(name: "Generate")])
    ])
)PM",items));
    assert(items.size()==1 && macros.macroHosts.at("Host")=="Sources/Host");
    std::vector<MacroBinding> bindings;
    string multi=R"PM(@freestanding(expression) public macro a() -> Int = #externalMacro(module: "Host", type: "A")
        @freestanding(expression) public macro b() -> Bool = #externalMacro(module: "Host", type: "B"))PM";
    assert(macroDeclarations(multi,bindings) && bindings.size()==2 && bindings[1].name=="b");
    bindings.clear();
    assert(!macroDeclarations(multi+" let x = 0",bindings));
    assert(ipm::buildSource(R"SW(Color("my-color") // Color("my-color"))SW",{{"my-color","myColor"}})==R"SW(Color.`myColor` // Color("my-color"))SW");
    assert(ipm::buildSource(R"IB(UIStoryboard(name: "Main", bundle: nil) // UIStoryboard(name: "Main"))IB",{},{"Main"}) ==
           R"IB(IPMStoryboard(name: "Main", bundle: nil) // UIStoryboard(name: "Main"))IB");
    assert(expandCalls("#id(#answer())",{{"id","@identity"},{"answer","42"}})=="(42)");
    auto chain=chained;
    chain.insert(chain.find("return ["),"let second = context.pluginWorkDirectoryURL.appending(path: \"Copy.swift\") ");
    chain.insert(chain.find("])]")+2,R"PM(, .buildCommand(executable: Path("/bin/cp"), arguments: [output.path, second.path], inputFiles: [output], outputFiles: [second]))PM");
    std::vector<CopyCommand> generated;
    assert(CopyPlugin().run(chain,generated) && generated.size()==2 && generated[1].input=="Templates/Value.txt");
    MacroBinding macro;string value;
    assert(macro.declaration(R"PM(@freestanding(expression) public macro answer() -> Int = #externalMacro(module: "Host", type: "AnswerMacro"))PM"));
    assert(macro.expansion(R"PM(import SwiftCompilerPlugin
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
)PM",value) && value=="42");
    assert(!macro.expansion("struct AnswerMacro: ExpressionMacro { static func expansion() -> ExprSyntax { return foo() } }",value));
    assert(expandCalls(R"PM(#answer() + /* #answer() */ #answer() + "#answer()" // #answer())PM",{{"answer","42"}})==R"PM(42 + /* #answer() */ 42 + "#answer()" // #answer())PM");
    assert(expandCalls("let x = #other()",{{"answer","42"}})=="let x = #other()");
    items.clear();
    assert(Reader().parse(R"PKG(
        #if (os(iOS) && arch(arm64)) && !targetEnvironment(simulator) && compiler(>=6.3)
        let package = Package(targets:[.target(name:"Phone")])
        #elseif compiler(<6.3)
        let package = Package(targets:[.target(name:"Old")])
        #else
        let package = Package(targets:[.target(name:"Other")])
        #endif
    )PKG",items) && items.size()==1 && items.front().name=="Phone");
    auto initCopy=chained;
    initCopy.replace(initCopy.find("URL(fileURLWithPath:"),3,".init");
    initCopy.insert(initCopy.find("arguments: [")+12,"\"-f\", ");
    assert(CopyPlugin().run(initCopy,command));
    macro.result="Double";
    assert(macro.expansion(R"PM(struct AnswerMacro: ExpressionMacro { static func expansion() -> ExprSyntax { return "3.14" } })PM",value) && value=="3.14");
    assert(expandCalls("#flip(flag)",{{"flip","@negate"}})=="!(flag)");
    Reader local;items.clear();
    assert(local.parse(R"(Package(dependencies:[.package(path:"Vendor/Lib")],targets:[.target(name:"Client")]))",items));
    assert(local.local==Words{"Vendor/Lib"});
    assert(!Reader().parse(R"(Package(dependencies:[.package(path:"../Outside")],targets:[.target(name:"Client")]))",items));
    string binary=R"(Package(targets:[.binaryTarget(name:"Lib",url:"https://github.com/team/project/archive.zip",checksum:")"+string(64,'a')+"\")])";
    items.clear();assert(Reader().parse(binary,items) && items[0].checksum.size()==64);
    binary.replace(binary.find("https:"),6,"http:");assert(!Reader().parse(binary,items));
    assert(!Reader().parse(R"(Package(targets:[.binaryTarget(name:"Lib",url:"https://github.com/team/project/archive.zip")]))",items));
    std::vector<uint8_t> data(256);
    auto put=[&](int i,unsigned x,bool big=false){for(int k=0;k<4;k++)data[i+(big?3-k:k)]=x>>(8*k);};
    put(0,0xcafebabe,true);put(4,1,true);put(8,0x0100000c,true);put(16,64,true);put(20,192,true);
    put(64,0xfeedfacf);put(68,0x0100000c);put(76,6);put(80,2);put(84,88);
    put(96,0x32);put(100,24);put(104,2);put(120,13);put(124,64);put(128,24);
    strcpy((char *)data.data()+144,"@rpath/Test.framework/Test");
    Image fat{data.data(),data.size()};
    assert(fat.arm64().iosFramework("Test") && !fat.arm64().iosFramework("Other"));
    put(104,7);assert(!fat.arm64().iosFramework("Test"));
    put(104,2);put(124,0xffffffff);assert(!fat.arm64().iosFramework("Test"));
    put(20,0xffffffff,true);assert(!fat.arm64().size);
}
