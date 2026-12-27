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
    string name,path;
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
    bool dependencies(){
        if(!take("["))return false;
        while(!take("]")){
            if(!take(".") || !take("package") || !take("(") || !take("url") || !take(":") || pos>=w.size())return false;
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
            if(!take(")") || needs.size()>=16)return false;
            needs.push_back({repo,kind,value});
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
                    }else{
                        Target item;
                        if(!take("target") || !take("(") || !args(&item,out) || item.name.empty() || out.size()>=8)return false;
                        if(item.path.empty())item.path="Sources/"+item.name;
                        out.push_back(item);
                    }
                    if(!take(",")){if(!take("]"))return false;break;}
                }
            }else if(t && key=="name"){if(!literal(t->name))return false;}
            else if(t && key=="path"){if(!literal(t->path))return false;}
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
        for(auto &v:w)if(v=="#" || v=="{" || v=="}")return false;
        while(pos<w.size() && w[pos]!="Package")++pos;
        return take("Package") && take("(") && args(nullptr,out) && pos==w.size() && !out.empty();
    }
};
}
