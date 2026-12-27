#pragma once
#include <algorithm>
#include <array>
#include <map>
#include <string>
#include <vector>
namespace localpm {
using Version=std::array<int,3>;
inline bool version(const std::string &s,Version &v){
    size_t i=0;
    for(int j=0;j<3;++j){
        if(j && (i>=s.size() || s[i++]!='.'))return false;
        size_t start=i;
        int n=0;
        while(i<s.size() && s[i]>='0' && s[i]<='9'){
            if(i-start>=9 || (i>start && s[start]=='0'))return false;
            n=n*10+s[i++]-'0';
        }
        if(i==start)return false;
        v[j]=n;
    }
    return i==s.size();
}
struct Requirement {
    std::string repo,kind,value;
    bool accepts(const Version &v)const{
        Version min;
        if(!version(value,min) || v<min)return false;
        return kind=="exact"?v==min:kind=="from" && v[0]==min[0];
    }
};
using Needs=std::vector<Requirement>;
struct Candidate {Version v;std::string sha,tag;};
using Picks=std::map<std::string,Candidate>;
// Recheck prior choices whenever transitive constraints are added.
template<class Tags,class Load>
bool solve(const Needs &needs,Picks &chosen,int &budget,Tags &tags,Load &load){
    std::string next;
    for(auto &r:needs){
        auto it=chosen.find(r.repo);
        if(it==chosen.end()){if(next.empty())next=r.repo;}
        else if(!r.accepts(it->second.v))return false;
    }
    if(next.empty())return true;
    if(chosen.size()>=7 || budget<=0)return false;
    auto options=tags(next);
    std::stable_sort(options.begin(),options.end(),[](auto &a,auto &b){return a.v>b.v;});
    for(auto &c:options){
        if(std::any_of(needs.begin(),needs.end(),[&](auto &r){return r.repo==next && !r.accepts(c.v);}))continue;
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
