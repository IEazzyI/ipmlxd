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
inline bool lex(const string &s,Words &w,bool macroBody=false){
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
                if(macroBody && s[i]=='\\' && i+1<s.size()){i+=2;continue;}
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
struct ManifestCondition {
    const Words &words; size_t &at;
    bool take(const string &s){
        if(at==words.size() || words[at]!=s)return false;
        ++at;return true;
    }
    bool primary(bool &result,int depth){
        if(depth>48 || at>=words.size())return false;
        if(take("!")){if(!primary(result,depth+1))return false;result=!result;return true;}
        if(take("("))return expression(result,depth+1) && take(")");
        string kind=words[at++];
        if(kind=="true" || kind=="false"){result=kind=="true";return true;}
        if(!take("(") || at>=words.size())return false;
        if(kind=="compiler"){
            bool lower=take("<");
            if(!lower && (!take(">") || !take("=")))return false;
            int parts[3]={};
            for(int i=0;i<3;i++){
                if(at>=words.size() || words[at].size()>4 || !numeric(words[at]))return false;
                for(char c:words[at++])parts[i]=parts[i]*10+c-'0';
                if(i==2 || !take("."))break;
            }
            // Version of the Swift compiler shipped in the unified IPA.
            result=(parts[0]<6 || (parts[0]==6 && (parts[1]<4 || (parts[1]==4 && parts[2]<=2))))!=lower;
            return take(")");
        }
        string value=words[at++];
        if(kind=="os")result=value=="iOS";
        else if(kind=="arch")result=value=="arm64";
        else if(kind=="targetEnvironment" && (value=="simulator" || value=="macCatalyst"))result=false;
        else return false;
        return take(")");
    }
    bool term(bool &result,int depth){
        if(!primary(result,depth))return false;
        while(take("&")){
            bool other;if(!take("&") || !primary(other,depth))return false;
            result=result && other;
        }
        return true;
    }
    bool expression(bool &result,int depth=0){
        if(!term(result,depth))return false;
        while(take("|")){
            bool other;if(!take("|") || !term(other,depth))return false;
            result=result || other;
        }
        return true;
    }
};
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
        bool match=false;
        ManifestCondition parser{tokens,i};
        if(!parser.expression(match))return false;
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
    string package;
    auto mutation=[&](size_t at){
        return at+2<active.size() &&
            ((active[at+1]=="+" && active[at+2]=="=") ||
             (active[at+1]=="." && (active[at+2]=="append" || (!package.empty() && active[at]==package))));
    };
    auto endExpression=[&](){
        size_t begin=i;
        int depth=0;
        for(;i<active.size();++i){
            auto &t=active[i];
            if(!depth && (t=="let" || t=="var" || t==";" || t=="import" || (i>begin && mutation(i))))break;
            if(t=="(" || t=="[")++depth;
            if(t==")" || t=="]")--depth;
            if(depth<0 || t=="{" || t=="}")return false;
        }
        return !depth && i>begin;
    };
    while(i<active.size()){
        if(active[i]=="import" && i+1<active.size()){i+=2;continue;}
        if(active[i]==";"){++i;continue;}
        if(mutation(i)){
            auto key=active[i++];
            string field;
            if(!package.empty() && key==package){
                if(active[i++]!=".")return false;
                field=active[i++];
                if(field!="targets" && field!="dependencies" && field!="products")return false;
            }
            Words extra;
            if(i+2<active.size() && active[i]=="." && active[i+1]=="append" && active[i+2]=="("){
                i+=3;
                bool many=i+1<active.size() && active[i]=="contentsOf" && active[i+1]==":";
                if(many)i+=2;
                size_t begin=i;int nesting=1;
                while(i<active.size()){
                    if(active[i]=="(")++nesting;
                    if(active[i]==")" && !--nesting)break;
                    ++i;
                }
                if(i==active.size() || i==begin)return false;
                if(!many)extra.push_back("[");
                if(!expand(begin,i,extra))return false;
                if(!many)extra.push_back("]");
                ++i;
            }else if(i+1<active.size() && active[i]=="+" && active[i+1]=="="){
                i+=2;size_t begin=i;
                if(!endExpression() || !expand(begin,i,extra))return false;
            }else return false;
            if(extra.size()<2 || extra.front()!="[" || extra.back()!="]")return false;
            if(field.empty()){
                auto found=bindings.find(key);
                if(found==bindings.end() || found->second.empty() || found->second.back()!="]")return false;
                found->second.push_back("+");
                found->second.insert(found->second.end(),extra.begin(),extra.end());
            }else{
                int depth=0;size_t slot=0;
                for(size_t n=1;n<result.size();++n){
                    if(result[n]=="(" || result[n]=="[")++depth;
                    if(result[n]==")" || result[n]=="]")--depth;
                    if(depth==1 && result[n]==field && n+1<result.size() && result[n+1]==":")slot=n+2;
                    if(slot)break;
                }
                if(result.empty() || result.back()!=")")return false;
                if(!slot){
                    result.pop_back();
                    if(result.back()!="(" && result.back()!=",")result.push_back(",");
                    result.insert(result.end(),{field,":"});
                    result.insert(result.end(),extra.begin(),extra.end());result.push_back(")");
                }else{
                    if(slot>=result.size() || result[slot]!="[")return false;
                    int brackets=0;
                    do{
                        if(result[slot]=="+")++slot;
                        if(slot>=result.size())return false;
                        if(result[slot]=="[")++brackets;
                        if(result[slot]=="]")--brackets;
                        ++slot;
                    }while(slot<result.size() && (brackets || result[slot]=="+"));
                    if(brackets)return false;
                    extra.insert(extra.begin(),"+");
                    result.insert(result.begin()+slot,extra.begin(),extra.end());
                }
            }
            continue;
        }
        string key;
        if(active[i]!="Package"){
            if((active[i]!="let" && active[i]!="var") || i+2>=active.size())return false;
            key=active[i+1];i+=2;
            while(i<active.size() && active[i]!="=")++i;
            if(++i>=active.size())return false;
        }
        size_t begin=i;
        bool constructor=active[i]=="Package";
        if(constructor){
            if(!result.empty())return false;
            package=key;
        }
        if(!endExpression())return false;
        if(constructor){
            if(!expand(begin,i,result))return false;
        }else{
            Words expression;
            if(bindings.count(key) || !expand(begin,i,expression))return false;
            bindings.emplace(key,std::move(expression));
        }
    }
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
    bool run(const string &body,std::vector<CopyCommand> &commands){
        if(!lex(body,tokens))return false;
        while(accept("import")){if(pos>=tokens.size())return false;++pos;}
        if(!sequence({"@","main"}))return false;
        accept("public");
        if(!accept("struct") || pos>=tokens.size())return false;
        ++pos;
        if(!sequence({":","BuildToolPlugin","{"}))return false;
        accept("public");
        if(!sequence({"func","createBuildCommands","(","context",":","PluginContext",",","target",":"}))return false;
        accept("any");
        if(!sequence({"Target",")"}))return false;
        accept("async");accept("throws");
        if(!sequence({"-",">","[","Command","]","{"}))return false;
        std::map<string,string> inputs,outputs;
        while(accept("let")){
            if(pos==tokens.size())return false;
            string key=tokens[pos++],path;
            if(accept(":") && !(accept("URL") || accept("Path")))return false;
            if(inputs.count(key) || outputs.count(key) || !accept("="))return false;
            bool package=false,output=false;
            if(accept("context")){
                if(!accept("."))return false;
                package=accept("package");
                if(package){if(!accept(".") || !(accept("directoryURL") || accept("directory")))return false;}
                else if(accept("pluginWorkDirectoryURL") || accept("pluginWorkDirectory"))output=true;
                else return false;
            }else if(accept("target")){
                if(!accept(".") || !(accept("directoryURL") || accept("directory")))return false;
            }else if(pos<tokens.size() && inputs.count(tokens[pos])){
                path=inputs.at(tokens[pos++]);
                package=path.find("@target/")!=0;
                if(!package)path.erase(0,8);
            }else return false;
            while(accept(".")){
                if(!(accept("appending") || accept("appendingPathComponent")) || !accept("("))return false;
                if(accept("path") && !accept(":"))return false;
                string part;
                if(!quote(part) || !accept(")"))return false;
                if(!path.empty())path+="/";
                path+=part;
            }
            if(path.empty() || !safe(path))return false;
            if(output){
                if(path.find('/')!=string::npos || path.size()>100)return false;
                outputs[key]=path;
            }else inputs[key]=package?path:"@target/"+path;
            accept(";");
        }
        accept("return");
        std::map<string,string> produced;
        if(!accept("["))return false;
        while(!accept("]")){
            accept("Command");
            if(!sequence({".","buildCommand","("}))return false;
            if(accept("displayName")){
                if(!accept(":") || pos>=tokens.size() || tokens[pos++].front()!='"' || !accept(","))return false;
            }
            if(!sequence({"executable",":"}))return false;
            if(accept(".")){if(!accept("init"))return false;
                if(!accept("("))return false;
                if(accept("fileURLWithPath") && !accept(":"))return false;
                if(!accept("\"/bin/cp\"") || !accept(")"))return false;
            }else if(accept("URL")){if(!sequence({"(","fileURLWithPath",":","\"/bin/cp\"",")"}))return false;}
            else if(!sequence({"Path","(","\"/bin/cp\"",")"}))return false;
            if(!sequence({",","arguments",":","["}))return false;
            auto pathArg=[&](string &key){
                if(pos==tokens.size())return false;
                key=tokens[pos++];
                if(!accept("."))return true;
                if(!(accept("path") || accept("string")))return false;
                return !accept("(") || accept(")");
            };
            if(accept("\"-f\"") && !accept(","))return false;
            string in,out;
            if(!pathArg(in) || !accept(",") || !pathArg(out) || (!inputs.count(in) && !produced.count(in)) || !outputs.count(out) || produced.count(out))return false;
            if(!sequence({"]",",","inputFiles",":","["}) || !accept(in.c_str()) ||
               !sequence({"]",",","outputFiles",":","["}) || !accept(out.c_str()) || !accept("]"))return false;
            accept(",");if(!accept(")") || commands.size()>=128)return false;
            produced[out]=inputs.count(in)?inputs.at(in):produced.at(in);
            commands.push_back({produced[out],outputs.at(out)});
            if(!accept(",")){if(!accept("]"))return false;break;}
        }
        return !commands.empty() && sequence({"}","}"}) && pos==tokens.size();
    }
    bool run(const string &body,CopyCommand &out){
        std::vector<CopyCommand> all;
        if(!run(body,all) || all.size()!=1)return false;
        out=all.front();return true;
    }
};
struct MacroBinding {
    string name,host,type,result;
    bool argument=false;
    bool declaration(const string &source){
        Words w;
        if(!lex(source,w))return false;
        return declarationTokens(w);
    }
    bool declarationTokens(const Words &w){
        if(w.size()<24)return false;
        size_t p=0;
        auto take=[&](const string &s){if(p==w.size() || w[p]!=s)return false;++p;return true;};
        while(take("import")){if(p==w.size())return false;++p;}
        if(!take("@") || !take("freestanding") || !take("(") || !take("expression") || !take(")"))return false;
        take("public");
        if(!take("macro") || p==w.size())return false;
        name=w[p++];
        if(take("<")){while(p<w.size() && !take(">"))++p;}
        if(!take("("))return false;
        argument=!take(")");
        if(argument){
            if(!take("_") || p==w.size())return false;
            ++p;if(!take(":"))return false;
            while(p<w.size() && w[p]!=")" && w[p]!=",")++p;
            if(!take(")"))return false;
        }
        if(!take("-") || !take(">") || p==w.size())return false;
        result.clear();
        while(p<w.size() && w[p]!="=")result+=w[p++];
        if(!take("=") || !take("#") || !take("externalMacro") || !take("(") || !take("module") || !take(":"))return false;
        auto quoted=[&](string &s){
            if(p>=w.size() || w[p].size()<3 || w[p][0]!='"')return false;
            s=w[p].substr(1,w[p].size()-2);++p;return safe(s);
        };
        return quoted(host) && take(",") && take("type") && take(":") && quoted(type) && take(")") && p==w.size();
    }
    bool expansion(const string &source,string &value)const{
        Words w;
        if(!lex(source,w,true))return false;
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
        if(argument){
            bool guard=eat("guard");
            string arg;
            if(eat("let")){
                if(it==w.end())return false;
                arg=*it++;
                if(!eat("=") || it==w.end())return false;
                ++it;
                if(!eat(".") || !(eat("arguments") || eat("argumentList")) || !eat(".") || !eat("first"))return false;
                if(!guard && !eat("!"))return false;
                if(guard && !eat("?"))return false;
                if(!eat(".") || !eat("expression"))return false;
                if(guard){
                    if(!eat("else") || !eat("{"))return false;
                    int depth=1;
                    while(it!=w.end() && depth){if(*it=="{")++depth;else if(*it=="}")--depth;++it;}
                    if(depth)return false;
                }
            }else return false;
            eat("return");
            if(eat(arg.c_str()))value="@identity";
            else{
                if(it==w.end())return false;
                auto literal=*it++;
                string expr="\\("+arg+")";
                string text="\\(literal: "+arg+".description)";
                string trimmed="\\(literal: "+arg+".trimmedDescription)";
                if(literal=="\""+trimmed+"\"")value="@description";
                else if(literal=="\"("+expr+", "+trimmed+")\"")value="@stringify";
                else if(literal=="\"!\\("+arg+")\"" || literal=="\"!("+expr+")\"")value="@negate";
                else if(literal=="\"("+expr+", "+text+")\"")value="@stringify";
                else if(literal=="\""+expr+"\"")value="@identity";
                else if(literal=="\""+text+"\"")value="@description";
                else return false;
            }
            return eat("}") && eat("}");
        }
        eat("return");
        if(it==w.end() || it->size()<3 || it->front()!='"')return false;
        value=it->substr(1,it->size()-2);++it;
        if(!eat("}") || !eat("}"))return false;
        if(result=="Double" || result=="Float"){
            auto dot=value.find('.');
            return dot!=string::npos && numeric(value.substr(0,dot)) && numeric(value.substr(dot+1));
        }
        if(result=="Int" && value.size()>1 && value[0]=='-')return numeric(value.substr(1));
        if(result!="Bool" && result!="Int")return false;
        return result=="Bool"?(value=="true" || value=="false"):numeric(value);
    }
};
// Parse a file of declarations as a unit. Reject any other code instead of dropping it.
inline bool macroDeclarations(const string &source,std::vector<MacroBinding> &all){
    Words words;
    if(!lex(source,words))return false;
    size_t start=0;
    for(size_t i=0;i<words.size();++i){
        if(words[i]!="@" || i+1==words.size() || words[i+1]!="freestanding")continue;
        size_t end=i+2;
        while(end<words.size() && words[end]!="@")++end;
        auto stop=end;
        if(stop>i && words[stop-1]==";")--stop;
        MacroBinding binding;
        if(!binding.declarationTokens(Words(words.begin()+start,words.begin()+stop)))return false;
        all.push_back(binding);start=end;i=end-1;
    }
    return !all.empty() && start==words.size();
}
inline bool expressionCall(const string &s,size_t &pos,const string &kind,string &replacement){
    if(pos>=s.size() || s[pos]!='(')return false;
    size_t start=pos+1;
    int depth=1;
    for(size_t i=start;i<s.size();++i){
        if(s.compare(i,2,"//")==0){i=s.find('\n',i);if(i==string::npos)return false;continue;}
        if(s.compare(i,2,"/*")==0){
            int comment=1;i+=2;
            while(i<s.size() && comment){
                if(!s.compare(i,2,"/*")){++comment;i+=2;}
                else if(!s.compare(i,2,"*/")){--comment;i+=2;}
                else ++i;
            }
            --i;continue;
        }
        if(s[i]=='"'){
            size_t n=!s.compare(i,3,"\"\"\"")?3:1;i+=n;
            while(i<s.size() && s.compare(i,n,string(n,'"'))){if(s[i]=='\\')++i;++i;}
            if(i>=s.size())return false;
            i+=n-1;continue;
        }
        if(s[i]=='(')++depth;
        if(s[i]!=')' || --depth)continue;
        auto first=s.find_first_not_of(" \r\n\t",start);
        if(first>=i || i-first>65536)return false;
        auto arg=s.substr(first,s.find_last_not_of(" \r\n\t",i-1)-first+1);
        string text="\"";
        for(char c:arg){
            if(c=='\n')text+="\\n";
            else if(c=='\r')text+="\\r";
            else if(c=='\t')text+="\\t";
            else {if(c=='"' || c=='\\')text+='\\';text+=c;}
        }
        text+='"';
        if(kind=="@identity")replacement="("+arg+")";
        else if(kind=="@negate")replacement="!("+arg+")";
        else if(kind=="@description")replacement=text;
        else if(kind=="@stringify")replacement="("+arg+", "+text+")";
        else return false;
        pos=i+1;return true;
    }
    return false;
}
// Only rewrite complete calls in code; preserve nested comments, strings and raw literals.
inline string expandOnce(const string &src,const std::map<string,string> &macros){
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
            if(found!=macros.end() && !found->second.empty() && found->second[0]=='@'){
                string replacement;
                if(expressionCall(src,j,found->second,replacement)){
                    out.append(src,start,i-start);out+=replacement;start=j;i=j;continue;
                }
            }else if(found!=macros.end() && src.compare(j,2,"()")==0){
                out.append(src,start,i-start);out+=found->second;start=j+2;i=start;continue;
            }
        }
        i=j;
    }
    out.append(src,start,string::npos);return out;
}
inline string expandCalls(const string &src,const std::map<string,string> &macros){
    // Expansions are literal or remove an invocation. Stop when no code changes.
    string result=src;
    for(unsigned pass=0;pass<64;++pass){
        auto next=expandOnce(result,macros);
        if(next==result)break;
        result.swap(next);
        if(result.find('#')==string::npos)break;
    }
    return result;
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
    string packageName;
    std::map<string,Words> products;
    std::map<string,string> aliases;
    bool readProducts(){
        if(!take("["))return false;
        while(!take("]")){
            if(!take("."))return false;
            if(take("library")){
                string name;Words members;
                if(!take("(") || !take("name") || !take(":") || !literal(name) || !take(",") || products.count(name))return false;
                if(take("type") && (!take(":") || !skip() || !take(",")))return false;
                if(!take("targets") || !take(":") || !list(members) || members.empty())return false;
                take(",");if(!take(")"))return false;
                products[name]=members;
            }else if(!skip())return false;
            if(!take(","))return take("]");
        }
        return true;
    }
    std::map<string,string> tools,macroHosts;
    bool dependencies(){
        if(!take("["))return false;
        while(!take("]")){
            if(!take(".") || !take("package") || !take("("))return false;
            string alias;
            if(take("name")){
                if(!take(":") || !literal(alias) || !take(","))return false;
            }
            if(take("path")){
                string dir;
                if(!take(":") || !literal(dir) || !take(")"))return false;
                if(!alias.empty())aliases[alias]=dir.substr(dir.find_last_of('/')+1);
                local.push_back(dir);
                if(!take(","))return take("]");
                continue;
            }
            if(!take("url") || !take(":") || pos>=w.size())return false;
            string url=w[pos++];
            if(url.size()>2 && url[url.size()-2]=='/')url.erase(url.size()-2,1);
            string prefix="\"https://github.com/";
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
            if(!alias.empty())aliases[alias]=repo.substr(repo.find_last_of('/')+1);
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
            string origin;bool enabled=true,required=false,product=false;
            if(take(".")){
                required=take("target");
                product=!required && take("product");
                if(!required && !product && !take("byName"))return false;
                if(!take("(") || !take("name") || !take(":") || !literal(name))return false;
                while(take(",")){
                    if(product && take("package")){
                        if(!take(":") || !literal(origin))return false;
                    }else if(take("condition")){
                        if(!take(":") || !condition(enabled,configuration) || !configuration.empty())return false;
                    }else return false;
                }
                if(!take(")"))return false;
            }else if(!literal(name))return false;
            if(enabled && product)target.options["usesProducts"].push_back(origin+":"+name);
            else if(enabled)target.options[required?"requiredTargets":"dependencies"].push_back(name);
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
            else if(!t && key=="products"){if(!readProducts())return false;}
            else if(!t && key=="name"){if(!literal(packageName))return false;}
            else if(!t && key=="targets"){
                if(!take("["))return false;
                while(!take("]")){
                    if(!take("."))return false;
                    if(take("testTarget") || take("executableTarget")){
                        if(!skip())return false;
                    }else if(take("macro")){
                        Target host;
                        if(!take("(") || !args(&host,out) || host.name.empty() || macroHosts.count(host.name))return false;
                        macroHosts[host.name]=host.path.empty()?"Sources/"+host.name:host.path;
                    }else if(take("plugin")){
                        string name,path;
                        if(!take("(") || !take("name") || !take(":") || !literal(name) || !take(",") || !take("capability") ||
                           !take(":") || !take(".") || !take("buildTool") || !take("(") || !take(")"))return false;
                        while(take(",")){
                            if(pos<w.size() && w[pos]==")")break;
                            if(take("dependencies")){
                                if(!take(":") || !take("[") || !take("]"))return false;
                            }else if(!take("path") || !take(":") || !literal(path))return false;
                        }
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
        if(!take("Package") || !take("(") || !args(nullptr,out) || pos!=w.size() || out.empty())return false;
        std::map<string,Words> exports;
        for(auto &product:products)for(auto &member:product.second)exports[member].push_back(product.first);
        for(auto &item:out){
            if(exports.count(item.name))item.options["providesProducts"]=exports.at(item.name);
            auto used=item.options.find("usesProducts");
            if(used!=item.options.end())for(auto &ref:used->second){
                auto sep=ref.find(':');auto alias=aliases.find(ref.substr(0,sep));
                if(alias!=aliases.end())ref=alias->second+ref.substr(sep);
            }
        }
        return true;
    }
};
}
