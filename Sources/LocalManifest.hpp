#pragma once
#include "LocalVersions.hpp"
#include <string>
#include <vector>
#include <map>
#include <cctype>

// Read literal declarations only. Never execute code from an archive.
namespace localpm {
using std::string;
using Words = std::vector<string>;
struct Target {
    string name,path,url,checksum,headers="include";
    bool binary=false;
    Words defines,plugins;
    std::map<string,Words> options;
    struct Resource {string path;bool copy;string locale;};
    bool explicitResources=false;
    std::vector<Resource> resources;
    const Resource *resource(const string &path)const{
        for(auto &r:resources)if(path==r.path || path.compare(0,r.path.size()+1,r.path+"/")==0)return &r;
        return nullptr;
    }
    Words exclude,sources;
    static bool matches(const string &file,const Words &paths){
        for(auto &p:paths) if(file==p || file.find(p+"/")==0)return true;
        return false;
    }
    bool include(const string &file,bool swift)const{
        return !matches(file,exclude) && (!swift || sources.empty() || matches(file,sources));
    }
};
inline bool safe(const string &s){
    string p="/"+s+"/";
    return !s.empty() && p.find("//")==string::npos && p.find("/../")==string::npos &&
        p.find("/./")==string::npos && s.find_first_of("\\:")==string::npos;
}
inline bool lex(const string &s,Words &w){
    if(s.size()>262144 || s.find('\0')!=string::npos)return false;
    for(size_t i=0;i<s.size();){
        if(w.size()>32000)return false;
        unsigned char c=s[i];
        if(isspace(c)){++i;continue;}
        if(s.compare(i,2,"//")==0){while(i<s.size() && s[i]!='\n')++i;continue;}
        if(s.compare(i,2,"/*")==0){
            i+=2; int depth=1;
            while(i<s.size() && depth){
                if(s.compare(i,2,"/*")==0){++depth;i+=2;}
                else if(s.compare(i,2,"*/")==0){--depth;i+=2;}
                else ++i;
            }
            if(depth)return false;
            continue;
        }
        size_t start=i++;
        if(c=='"'){
            while(i<s.size() && s[i]!='"'){
                if(s[i]=='\\' || s[i]=='\n')return false;
                ++i;
            }
            if(i==s.size())return false;
            ++i;
        }else if(isalnum(c)||c=='_'){
            while(i<s.size() && (isalnum((unsigned char)s[i])||s[i]=='_'))++i;
        }
        w.push_back(s.substr(start,i-start));
    }
    return true;
}
// Evaluate a bounded subset of manifest expressions without running a host executable.
inline bool evaluate(Words &tokens){
    Words active;
    struct Condition {bool parent,matched,otherwise;};
    std::vector<Condition> conditions;
    bool enabled=true;
    for(size_t i=0;i<tokens.size();){
        const auto &t=tokens[i++];
        if(t!="#"){if(enabled)active.push_back(t);continue;}
        if(i==tokens.size())return false;
        auto op=tokens[i++];
        if(op=="endif"){
            if(conditions.empty())return false;
            enabled=conditions.back().parent;conditions.pop_back();continue;
        }
        if(op=="else"){
            if(conditions.empty() || conditions.back().otherwise)return false;
            auto &c=conditions.back();enabled=c.parent && !c.matched;c.otherwise=true;continue;
        }
        if(op!="if" && op!="elseif")return false;
        bool negate=i<tokens.size() && tokens[i]=="!";
        if(negate)++i;
        if(i+3>=tokens.size() || tokens[i+1]!="(" || tokens[i+3]!=")")return false;
        auto kind=tokens[i],value=tokens[i+2];i+=4;
        if(kind!="os" && kind!="arch")return false;
        bool match=(kind=="os"?value=="iOS":value=="arm64")!=negate;
        if(op=="if")conditions.push_back({enabled,false,false});
        if(conditions.empty() || conditions.back().otherwise)return false;
        auto &c=conditions.back();enabled=c.parent && !c.matched && match;c.matched|=match;
    }
    if(!conditions.empty())return false;
    std::map<string,Words> bindings;
    Words result;
    size_t bytes=0;
    auto expand=[&](size_t a,size_t b,Words &dest){
        for(size_t j=a;j<b;j++){
            auto &word=active[j];
            auto it=bindings.find(word);
            bool replace=it!=bindings.end() && (j==a || active[j-1]!=".") && (j+1==b || active[j+1]!=":");
            if(replace){
                for(auto &v:it->second){
                    if((bytes+=v.size()+1)>1048576)return false;
                    dest.push_back(v);
                }
            }else{
                if((bytes+=word.size()+1)>1048576)return false;
                dest.push_back(word);
            }
        }
        return true;
    };
    size_t i=0;
    while(i<active.size()){
        if(active[i]=="import" && i+1<active.size()){i+=2;continue;}
        if(active[i]==";"){++i;continue;}
        if(active[i]=="Package")break;
        if((active[i]!="let" && active[i]!="var") || i+2>=active.size())return false;
        auto key=active[i+1];i+=2;
        while(i<active.size() && active[i]!="=")++i;
        if(++i>=active.size())return false;
        if(active[i]=="Package")break;
        size_t begin=i;int depth=0;
        for(;i<active.size();i++){
            auto &t=active[i];
            if(!depth && (t=="let" || t=="var" || t==";" || t=="import"))break;
            if(t=="(" || t=="[")++depth;
            if(t==")" || t=="]")--depth;
            if(depth<0 || t=="{" || t=="}")return false;
        }
        Words expression;
        if(depth || i==begin || bindings.count(key) || !expand(begin,i,expression))return false;
        bindings.emplace(key,std::move(expression));
    }
    if(!expand(i,active.size(),result))return false;
    tokens.clear();
    for(size_t j=0;j<result.size();++j){
        auto &word=result[j];
        if(word=="{" || word=="}")return false;
        if(word=="+" && !tokens.empty() && j+1<result.size()){
            if(tokens.back()=="]" && result[j+1]=="["){
                tokens.pop_back();++j;
                if(!tokens.empty() && tokens.back()!="[" && tokens.back()!="," && j+1<result.size() && result[j+1]!="]")tokens.push_back(",");
                continue;
            }
            if(tokens.back()[0]=='"' && result[j+1][0]=='"'){
                tokens.back().pop_back();tokens.back()+=result[++j].substr(1);continue;
            }
        }
        tokens.push_back(word);
    }
    if(!tokens.empty() && tokens.back()==";")tokens.pop_back();
    return !tokens.empty();
}
// Interpret copy-only BuildToolPlugin commands as data. No process launch or shell.
struct CopyCommand {string input,output;};
struct CopyPlugin{
    Words tokens;
    size_t pos=0;
    bool accept(const char *s){if(pos==tokens.size() || tokens[pos]!=s)return false;++pos;return true;}
    bool sequence(std::initializer_list<const char *> words){
        for(auto token:words)if(!accept(token))return false;
        return true;
    }
    bool quote(string &path){
        if(pos>=tokens.size() || tokens[pos][0]!='"')return false;
        path=tokens[pos].substr(1,tokens[pos].size()-2);++pos;
        return safe(path);
    }
    bool run(const string &body,CopyCommand &out){
        if(!lex(body,tokens))return false;
        while(accept("import")){if(pos>=tokens.size())return false;++pos;}
        if(!sequence({"@","main","struct"}) || pos>=tokens.size())return false;
        ++pos;
        if(!sequence({":","BuildToolPlugin","{","func","createBuildCommands","(","context",":","PluginContext",",","target",":"}))return false;
        accept("any");
        if(!sequence({"Target",")"}))return false;
        accept("async");accept("throws");
        if(!sequence({"-",">","[","Command","]","{"}))return false;
        if(!sequence({"let","input","=","context",".","package",".","directoryURL",".","appending","(","path",":"}) ||
           !quote(out.input) || !accept(")"))return false;
        if(!sequence({"let","output","=","context",".","pluginWorkDirectoryURL",".","appending","(","path",":"}) ||
           !quote(out.output) || !accept(")"))return false;
        if(out.output.find('/')!=string::npos || out.output.size()<7 || out.output.substr(out.output.size()-6)!=".swift")return false;
        if(!sequence({"return","[",".","buildCommand","("}))return false;
        if(accept("displayName")){
            string display;
            if(!accept(":") || !quote(display) || !accept(","))return false;
        }
        return sequence({"executable",":","URL","(","fileURLWithPath",":","\"/bin/cp\"",")",",",
            "arguments",":","[","input",".","path",",","output",".","path","]",",",
            "inputFiles",":","[","input","]",",","outputFiles",":","[","output","]",")","]","}","}"}) && pos==tokens.size();
    }
};
struct MacroBinding {
    string name,host,type,result;
    bool declaration(const string &source){
        Words w;
        if(!lex(source,w) || w.size()!=25)return false;
        name=w[7];result=w[12];
        if((result!="Bool" && result!="Int") || w[19].size()<3 || w[23].size()<3 ||
           w[19][0]!='"' || w[23][0]!='"')return false;
        host=w[19].substr(1,w[19].size()-2);type=w[23].substr(1,w[23].size()-2);
        return w==Words{"@","freestanding","(","expression",")","public","macro",name,"(",")","-",">",result,
            "=","#","externalMacro","(","module",":",w[19],",","type",":",w[23],")"};
    }
    bool expansion(const string &source,string &value)const{
        Words w;
        if(!lex(source,w))return false;
        auto start=std::find(w.begin(),w.end(),type);
        if(start==w.end() || start==w.begin() || *(start-1)!="struct")return false;
        auto it=start+1;
        auto eat=[&](const char *word){if(it==w.end() || *it!=word)return false;++it;return true;};
        if(!eat(":") || !eat("ExpressionMacro") || !eat("{"))return false;
        eat("public");
        if(!eat("static") || !eat("func") || !eat("expansion") || !eat("("))return false;
        while(it!=w.end() && *it!=")" && *it!="{")++it;
        if(!eat(")"))return false;
        eat("throws");
        if(!eat("-") || !eat(">") || !eat("ExprSyntax") || !eat("{"))return false;
        eat("return");
        if(it==w.end() || it->size()<3 || it->front()!='"')return false;
        value=it->substr(1,it->size()-2);++it;
        if(!eat("}") || !eat("}"))return false;
        return result=="Bool"?(value=="true" || value=="false"):numeric(value);
    }
};
// Only rewrite complete calls in code; preserve nested comments, strings and raw literals.
inline string expandCalls(const string &src,const std::map<string,string> &macros){
    string out;size_t start=0;
    for(size_t i=0;i<src.size();){
        if(src.compare(i,2,"//")==0){i=src.find('\n',i);continue;}
        if(src.compare(i,2,"/*")==0){
            size_t depth=1;i+=2;
            while(i<src.size() && depth){
                if(src.compare(i,2,"/*")==0){++depth;i+=2;}
                else if(src.compare(i,2,"*/")==0){--depth;i+=2;}
                else ++i;
            }
            continue;
        }
        if(src[i]!='"' && src[i]!='#'){++i;continue;}
        size_t j=i;while(j<src.size() && src[j]=='#')++j;
        if(j<src.size() && src[j]=='"'){
            size_t n=src.compare(j,3,"\"\"\"")==0?3:1;
            auto end=string(n,'"')+string(j-i,'#');
            i=j+n;
            while(i<src.size()){
                if(src.compare(i,end.size(),end)==0){i+=end.size();break;}
                if(src[i]=='\\')++i;
                ++i;
            }
            continue;
        }
        if(j==i+1){
            size_t a=j;
            while(j<src.size() && (isalnum((unsigned char)src[j]) || src[j]=='_'))++j;
            auto found=macros.find(src.substr(a,j-a));
            if(found!=macros.end() && src.compare(j,2,"()")==0){
                out.append(src,start,i-start);out+=found->second;start=j+2;i=start;continue;
            }
        }
        i=j;
    }
    out.append(src,start,string::npos);return out;
}
struct Reader {
    Words w;
    size_t pos=0;
    bool take(const string &s){if(pos>=w.size() || w[pos]!=s)return false;++pos;return true;}
    bool literal(string &s){
        if(pos>=w.size() || w[pos][0]!='"')return false;
        auto &v=w[pos++];s=v.substr(1,v.size()-2);return safe(s);
    }
    bool list(Words &out){
        if(!take("["))return false;
        while(!take("]")){
            string s;if(!literal(s))return false;
            out.push_back(s);
            if(!take(","))return take("]");
        }
        return true;
    }
    bool skip(){
        Words stack;size_t start=pos;
        while(pos<w.size()){
            auto &v=w[pos];
            if(stack.empty() && (v=="," || v==")"))break;
            if(v=="(")stack.push_back(")");
            if(v=="[")stack.push_back("]");
            if(v==")"||v=="]"){
                if(stack.empty() || stack.back()!=v)return false;
                stack.pop_back();
            }
            ++pos;
        }
        return stack.empty() && pos>start;
    }
    Needs needs;
    Words local;
    std::map<string,string> tools,macroHosts;
    bool dependencies(){
        if(!take("["))return false;
        while(!take("]")){
            if(!take(".") || !take("package") || !take("("))return false;
            if(take("name")){
                string alias;if(!take(":") || !literal(alias) || !take(","))return false;
            }
            if(take("path")){
                string dir;
                if(!take(":") || !literal(dir) || !take(")"))return false;
                local.push_back(dir);
                if(!take(","))return take("]");
                continue;
            }
            if(!take("url") || !take(":") || pos>=w.size())return false;
            string url=w[pos++],prefix="\"https://github.com/";
            bool gitlab=url.find("\"https://gitlab.com/")==0;
            if(gitlab)prefix="\"https://gitlab.com/";
            if(url.find(prefix)!=0 || url.back()!='"' || url.size()>200)return false;
            string repo=url.substr(prefix.size(),url.size()-prefix.size()-1);
            if(repo.size()>4 && repo.substr(repo.size()-4)==".git")repo.resize(repo.size()-4);
            if(!safe(repo) || repo.find('/')==string::npos || (!gitlab && std::count(repo.begin(),repo.end(),'/')!=1))return false;
            for(auto &c:repo){
                if(!isalnum((unsigned char)c) && c!='-' && c!='_' && c!='.' && c!='/')return false;
                if(!gitlab)c=tolower((unsigned char)c);
            }
            if(gitlab)repo="gitlab.com:"+repo;
            if(!take(",") || pos>=w.size())return false;
            string kind,value;
            if(take(".")){
                if(pos>=w.size())return false;
                kind=w[pos++];
                if(!take("("))return false;
                if(kind=="upToNextMinor" || kind=="upToNextMajor"){
                    if(!take("from") || !take(":"))return false;
                    kind=kind=="upToNextMinor"?"minor":"from";
                }
                if(!literal(value) || !take(")"))return false;
            }else if(w[pos][0]=='"'){
                string upper;
                if(!literal(value) || !take(".") || !take("."))return false;
                if(take("<"))kind="open";
                else if(take("."))kind="closed";
                else return false;
                if(!literal(upper))return false;
                value+=":"+upper;
            }else{
                kind=w[pos++];
                if(!take(":") || !literal(value))return false;
            }
            if(!Requirement{repo,kind,value}.valid())return false;
            take(",");
            if(!take(")") || needs.size()>=64)return false;
            needs.push_back({repo,kind,value});
            if(!take(","))return take("]");
        }
        return true;
    }
    string locale;
    // Interpret BuildSettingCondition and TargetDependencyCondition for the iOS destination.
    bool condition(bool &enabled,string &configuration){
        if(!take(".") || !take("when") || !take("("))return false;
        bool platform=false;
        do {
            if(take("platforms")){
                if(platform || !take(":") || !take("["))return false;
                platform=true;enabled=false;
                while(!take("]")){
                    if(!take(".") || pos>=w.size())return false;
                    if(w[pos++]=="iOS")enabled=true;
                    if(!take(",")){if(!take("]"))return false;break;}
                }
            }else if(take("configuration")){
                if(!configuration.empty() || !take(":") || !take("."))return false;
                if(take("debug"))configuration="Debug";
                else if(take("release"))configuration="Release";
                else return false;
            }else return false;
        }while(take(","));
        return take(")");
    }
    bool settings(Target &target,bool linker,string lang=""){
        if(!take("["))return false;
        while(!take("]")){
            string name,configuration,key;
            bool enabled=true;
            if(!take("."))return false;
            if(!lang.empty()){
                if(take("define"))key=lang+"Defines";
                else if(take("headerSearchPath"))key=lang+"Paths";
                else return false;
            }
            else if(linker && take("linkedFramework"))key="frameworks";
            else if(linker && take("linkedLibrary"))key="libraries";
            else if(!linker && take("define"))key="defines";
            else if(!linker && take("enableUpcomingFeature"))key="upcoming";
            else if(!linker && take("enableExperimentalFeature"))key="experimental";
            else return false;
            if(!take("("))return false;
            if(key==lang+"Paths" && take("\".\""))name=".";
            else if(!literal(name))return false;
            if(name.empty())return false;
            if(key==lang+"Paths"){
                if(name.size()>256)return false;
            }else if(name.size()>128 || name.find_first_not_of(linker?
              "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_+.-":
              "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")!=string::npos ||
              name.front()=='-' || name.front()=='.')return false;
            bool more=take(",");
            if(more && !lang.empty() && key==lang+"Defines" && take("to")){
                string value;
                if(!take(":") || !literal(value))return false;
                name+="="+value;more=take(",");
            }
            if(more && !condition(enabled,configuration))return false;
            if(!take(")"))return false;
            if(enabled){
                if(key=="defines" && configuration.empty())target.defines.push_back(name);
                else target.options[key+configuration].push_back(name);
            }
            if(!take(","))return take("]");
        }
        return true;
    }
    bool dependenciesOf(Target &target){
        if(!take("["))return false;
        while(!take("]")){
            string name,configuration;
            bool enabled=true,required=false;
            if(take(".")){
                required=take("target");
                bool product=!required && take("product");
                if(!required && !product && !take("byName"))return false;
                if(!take("(") || !take("name") || !take(":") || !literal(name))return false;
                while(take(",")){
                    if(product && take("package")){
                        string origin;
                        if(!take(":") || !literal(origin))return false;
                    }else if(take("condition")){
                        if(!take(":") || !condition(enabled,configuration) || !configuration.empty())return false;
                    }else return false;
                }
                if(!take(")"))return false;
            }else if(!literal(name))return false;
            if(enabled)target.options[required?"requiredTargets":"dependencies"].push_back(name);
            if(!take(","))return take("]");
        }
        return true;
    }
    bool resourceRules(Target &target){
        if(!take("["))return false;
        target.explicitResources=true;
        while(!take("]")){
            if(!take("."))return false;
            bool copy=take("copy");
            if(!copy && !take("process"))return false;
            string path,locale;
            if(!take("(") || !literal(path))return false;
            if(!copy && take(",")){
                if(!take("localization") || !take(":") || !take("."))return false;
                if(take("base"))locale="Base";
                else if(take("default"))locale="@";
                else return false;
            }
            if(!take(")"))return false;
            target.resources.push_back({path,copy,locale});
            if(!take(","))return take("]");
        }
        return true;
    }
    bool args(Target *t,std::vector<Target> &out){
        std::map<string,bool> seen;
        while(pos<w.size()){
            if(take(")"))return true;
            auto key=w[pos++];
            if(seen[key] || !take(":"))return false;
            seen[key]=true;
            if(!t && key=="dependencies"){if(!dependencies())return false;}
            else if(!t && key=="targets"){
                if(!take("["))return false;
                while(!take("]")){
                    if(!take("."))return false;
                    if(take("testTarget")){
                        if(!skip())return false;
                    }else if(take("macro")){
                        Target host;
                        if(!take("(") || !args(&host,out) || host.name.empty() || macroHosts.count(host.name))return false;
                        macroHosts[host.name]=host.path.empty()?"Sources/"+host.name:host.path;
                    }else if(take("plugin")){
                        string name,path;
                        if(!take("(") || !take("name") || !take(":") || !literal(name) || !take(",") || !take("capability") ||
                           !take(":") || !take(".") || !take("buildTool") || !take("(") || !take(")"))return false;
                        if(take(",")){if(!take("path") || !take(":") || !literal(path))return false;}
                        if(!take(")") || tools.count(name))return false;
                        tools[name]=path.empty()?"Plugins/"+name:path;
                    }else{
                        Target item;
                        item.binary=take("binaryTarget");
                        if((!item.binary && !take("target")) || !take("(") || !args(&item,out) || item.name.empty())return false;
                        if(item.binary){
                            if(item.path.empty()==item.url.empty() || !item.defines.empty() || !item.plugins.empty())return false;
                            if(item.url.empty()!=item.checksum.empty())return false;
                        }
                        if(item.path.empty())item.path="Sources/"+item.name;
                        out.push_back(item);
                    }
                    if(!take(",")){if(!take("]"))return false;break;}
                }
            }else if(t && key=="name"){if(!literal(t->name))return false;}
            else if(t && t->binary && key=="url"){
                if(pos>=w.size() || w[pos][0]!='"')return false;
                auto url=w[pos++];url=url.substr(1,url.size()-2);
                if(url.size()>1024 || (url.find("https://github.com/")!=0 && url.find("https://gitlab.com/")!=0) ||
                   url.size()<5 || url.substr(url.size()-4)!=".zip" || url.find("..")!=string::npos ||
                   url.find_first_of(" ?#@")!=string::npos)return false;
                t->url=url;
            }
            else if(t && t->binary && key=="checksum"){
                if(!literal(t->checksum) || t->checksum.size()!=64 || t->checksum.find_first_not_of("0123456789abcdef")!=string::npos)return false;
            }
            else if(t && key=="plugins"){
                if(!take("["))return false;
                while(!take("]")){
                    string name;
                    if(!take(".") || !take("plugin") || !take("(") || !take("name") || !take(":") || !literal(name) || !take(")"))return false;
                    t->plugins.push_back(name);
                    if(!take(",")){if(!take("]"))return false;break;}
                }
            }
            else if(t && (key=="swiftSettings" || key=="linkerSettings")){
                if(!settings(*t,key=="linkerSettings"))return false;
            }
            else if(t && key=="dependencies"){if(!dependenciesOf(*t))return false;}
            else if(t && key=="resources"){if(!resourceRules(*t))return false;}
            else if(!t && key=="defaultLocalization"){if(!literal(locale))return false;}
            else if(t && key=="path"){if(!literal(t->path))return false;}
            else if(t && key=="publicHeadersPath"){if(take("\".\""))t->headers=".";else if(!literal(t->headers))return false;}
            else if(t && (key=="cSettings" || key=="cxxSettings")){
                if(!settings(*t,false,key=="cSettings"?"c":"cxx"))return false;
            }
            else if(t && key=="exclude"){if(!list(t->exclude))return false;}
            else if(t && key=="sources"){if(!list(t->sources)||t->sources.empty())return false;}
            else if(t && key!="dependencies" && key!="resources")return false;
            else if(!skip())return false;
            if(!take(","))return take(")");
        }
        return false;
    }
    bool parse(const string &s,std::vector<Target> &out){
        if(!lex(s,w))return false;
        if(w.empty())return true; // old source-only exports
        if(!evaluate(w))return false;
        return take("Package") && take("(") && args(nullptr,out) && pos==w.size() && !out.empty();
    }
};
}
