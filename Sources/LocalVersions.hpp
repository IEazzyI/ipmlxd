#pragma once
#include <algorithm>
#include <array>
#include <map>
#include <string>
#include <vector>
namespace localpm {
using Str=std::string;
inline bool numeric(const Str &s){return !s.empty() && s.find_first_not_of("0123456789")==Str::npos;}
inline bool identifiers(Str s,bool pre,std::vector<Str> &parts){
    for(;;){
        auto dot=s.find('.');
        auto part=s.substr(0,dot);
        if(part.empty() || (pre && numeric(part) && part.size()>1 && part.front()=='0') ||
           part.find_first_not_of("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ-")!=Str::npos)return false;
        parts.push_back(part);
        if(dot==Str::npos)return true;
        s.erase(0,dot+1);
    }
}
struct Version {
    std::array<int,3> core{};
    std::vector<Str> pre{};
    bool operator==(const Version &b)const{return core==b.core && pre==b.pre;}
    bool operator<(const Version &b)const{
        if(core!=b.core)return core<b.core;
        if(pre.empty()!=b.pre.empty())return !pre.empty();
        for(size_t i=0;i<std::min(pre.size(),b.pre.size());i++){
            auto &x=pre[i],&y=b.pre[i];
            if(x==y)continue;
            if(numeric(x)!=numeric(y))return numeric(x);
            if(numeric(x) && x.size()!=y.size())return x.size()<y.size();
            return x<y;
        }
        return pre.size()<b.pre.size();
    }
    bool operator>(const Version &b)const{return b<*this;}
};
inline bool version(Str s,Version &v){
    if(s.empty() || s.size()>128)return false;
    v={};
    auto plus=s.find('+');
    std::vector<Str> parts;
    if(plus!=Str::npos){
        if(!identifiers(s.substr(plus+1),false,parts))return false;
        s.resize(plus);parts.clear();
    }
    auto dash=s.find('-');
    if(dash!=Str::npos){
        if(!identifiers(s.substr(dash+1),true,v.pre))return false;
        s.resize(dash);
    }
    if(!identifiers(s,true,parts) || parts.size()!=3)return false;
    for(int i=0;i<3;i++){
        if(!numeric(parts[i]) || parts[i].size()>9)return false;
        for(char c:parts[i])v.core[i]=10*v.core[i]+(c-'0');
    }
    return true;
}
struct Candidate {Version v;Str sha,tag,refKind{};};
struct Requirement {
    Str repo,kind,value;
    bool valid()const{
        if(kind=="revision")return value.size()==40 && value.find_first_not_of("0123456789abcdef")==Str::npos;
        if(kind=="branch")return !value.empty() && value.size()<=150 && value.front()!='/' && value.back()!='/' &&
            value.find("..")==Str::npos && value.find_first_not_of("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_./-")==Str::npos;
        Version lo,hi;
        auto sep=value.find(':');
        if(!version(value.substr(0,sep),lo))return false;
        if(sep==Str::npos)return kind=="exact" || kind=="from" || kind=="minor";
        return (kind=="open" || kind=="closed") && version(value.substr(sep+1),hi) && !(hi<lo);
    }
    bool accepts(const Candidate &c)const{
        if(kind=="branch" || kind=="revision")return c.refKind==kind && c.tag==value;
        if(!c.refKind.empty())return false;
        Version lo,hi;auto sep=value.find(':');
        if(!version(value.substr(0,sep),lo) || c.v<lo)return false;
        if(kind=="exact")return c.v==lo;
        if(sep!=Str::npos){
            if(!version(value.substr(sep+1),hi) || (lo.pre.empty() && hi.pre.empty() && !c.v.pre.empty()))return false;
            return c.v<hi || (kind=="closed" && c.v==hi);
        }
        return (c.v.pre.empty() || !lo.pre.empty()) && c.v.core[0]==lo.core[0] &&
            (kind=="from" || (kind=="minor" && c.v.core[1]==lo.core[1]));
    }
};
using Needs=std::vector<Requirement>;
using Picks=std::map<std::string,Candidate>;
// Recheck prior choices whenever transitive constraints are added.
template<class Tags,class Load>
bool solve(const Needs &needs,Picks &chosen,int &budget,Tags &tags,Load &load){
    std::string next;
    for(auto &r:needs){
        auto it=chosen.find(r.repo);
        if(it==chosen.end()){if(next.empty())next=r.repo;}
        else if(!r.accepts(it->second))return false;
    }
    if(next.empty())return true;
    if(chosen.size()>=7 || budget<=0)return false;
    auto options=tags(*std::find_if(needs.begin(),needs.end(),[&](auto &r){return r.repo==next;}));
    std::stable_sort(options.begin(),options.end(),[](auto &a,auto &b){return a.v>b.v;});
    for(auto &c:options){
        if(std::any_of(needs.begin(),needs.end(),[&](auto &r){return r.repo==next && !r.accepts(c);}))continue;
        if(--budget<0)return false;
        Needs expanded=needs;
        if(!load(next,c,expanded))continue;
        chosen[next]=c;
        if(solve(expanded,chosen,budget,tags,load))return true;
        chosen.erase(next);
    }
    return false;
}
}
