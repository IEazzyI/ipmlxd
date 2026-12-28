#pragma once
#include <string>
#include <map>
#include <set>
#include <cctype>
namespace ipm {
// Mask declarations in the temporary compiler input only. Preserve byte offsets.
inline std::string buildSource(std::string s,const std::map<std::string,std::string> &colors={},const std::set<std::string> &boards={}) {
    if(boards.empty() && colors.empty() && s.find("#Preview")==std::string::npos)return s;
    using std::string;
    size_t start=string::npos;
    int depth=0, parens=0;
    for(size_t i=0;i<s.size();){
        if(!s.compare(i,2,"//")){
            i=s.find_first_of("\r\n",i+2);
            if(i==string::npos)break;
            continue;
        }
        if(!s.compare(i,2,"/*")){
            int nesting=1;i+=2;
            while(i<s.size() && nesting){
                if(!s.compare(i,2,"/*")){++nesting;i+=2;}
                else if(!s.compare(i,2,"*/")){--nesting;i+=2;}
                else ++i;
            }
            continue;
        }
        size_t q=i;
        while(q<s.size() && s[q]=='#')++q;
        if(q<s.size() && s[q]=='"'){
            string hashes(q-i,'#'), quotes(!s.compare(q,3,"\"\"\"")?3:1,'"');
            string end=quotes+hashes, escape="\\"+hashes;
            i=q+quotes.size();
            while(i<s.size()){
                if(!s.compare(i,end.size(),end)){i+=end.size();break;}
                if(!s.compare(i,escape.size(),escape))i+=escape.size()+1;
                else ++i;
            }
            continue;
        }
        if(start==string::npos && !boards.empty() && !s.compare(i,13,"UIStoryboard(") &&
           (!i || (!std::isalnum((unsigned char)s[i-1]) && s[i-1]!='_' && s[i-1]!='.'))){
            auto k=s.find_first_not_of(" \t\n\r",i+13);
            if(k!=string::npos && !s.compare(k,5,"name:")){
                k=s.find_first_not_of(" \t\n\r",k+5);
                if(k!=string::npos && s[k]=='"'){
                    auto end=s.find('"',k+1);
                    if(end!=string::npos && boards.count(s.substr(k+1,end-k-1))){
                        s.replace(i,12,"IPMStoryboard");i+=13;continue;
                    }
                }
            }
        }
        if(start==string::npos && !colors.empty() && !s.compare(i,7,"Color(\"") &&
           (!i || (!std::isalnum((unsigned char)s[i-1]) && s[i-1]!='_' && s[i-1]!='.'))){
            auto end=s.find('"',i+7);
            if(end!=string::npos && end-i<=167 && end+1<s.size() && s[end+1]==')'){
                auto match=colors.find(s.substr(i+7,end-i-7));
                if(match!=colors.end()){
                    auto value="Color.`"+match->second+"`";
                    s.replace(i,end+2-i,value);i+=value.size();continue;
                }
            }
        }
        if(start==string::npos && !s.compare(i,8,"#Preview")){
            size_t line=s.find_last_of("\r\n",i);
            size_t next=s.find_first_not_of(" \t\r\n",i+8);
            if(s.find_first_not_of(" \t",line==string::npos?0:line+1)==i &&
               next!=string::npos && (s[next]=='{' || s[next]=='(')){
                start=i;depth=parens=0;i=next;continue;
            }
        }
        char c=s[i++];
        if(start==string::npos)continue;
        if(!depth && c=='(')++parens;
        else if(!depth && c==')' && parens>0)--parens;
        else if(!parens && c=='{')++depth;
        else if(!parens && c=='}' && depth && !--depth){
            for(size_t n=start;n<i;n++)if(s[n]!='\r' && s[n]!='\n')s[n]=' ';
            start=string::npos;
        }else if(!depth && !parens && !std::isspace((unsigned char)c))start=string::npos;
    }
    return s;
}
}
