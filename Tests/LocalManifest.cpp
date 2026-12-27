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
}
