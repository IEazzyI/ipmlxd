#include "../Sources/LocalManifest.hpp"
#include <cassert>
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
}
