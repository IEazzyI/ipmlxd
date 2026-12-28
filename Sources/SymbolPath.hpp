#pragma once
#include <cstdlib>
#include <cmath>
#include <cctype>
namespace ipm {
template<class Emit> bool symbolPath(const char *p,Emit emit){
    auto space=[&](){while(*p && (std::isspace((unsigned char)*p) || *p==','))++p;};
    double x=0,y=0,startX=0,startY=0;
    char op=0;bool started=false;
    for(;;){
        space();
        if(!*p)return started;
        if(std::isalpha((unsigned char)*p))op=*p++;
        char kind=(char)std::toupper((unsigned char)op);
        if(!started && kind!='M')return false;
        if(kind=='Z'){emit('Z',nullptr);x=startX;y=startY;op=0;continue;}
        int count=kind=='C'?6:kind=='Q'?4:(kind=='M'||kind=='L')?2:(kind=='H'||kind=='V')?1:0;
        if(!count)return false;
        double v[6]={};
        for(int i=0;i<count;i++){
            space();char *end=nullptr;
            double n=std::strtod(p,&end);
            if(end==p || !std::isfinite(n))return false;
            p=end;
            bool vertical=(i%2==1 || kind=='V');
            v[i]=n+(op!=kind?(vertical?y:x):0);
            if(std::abs(v[i])>1e7)return false;
        }
        if(kind=='H'){v[1]=y;kind='L';count=2;}
        if(kind=='V'){v[1]=v[0];v[0]=x;kind='L';count=2;}
        x=v[count-2];y=v[count-1];
        if(kind=='M'){startX=x;startY=y;started=true;op=op=='m'?'l':'L';}
        emit(kind,v);
    }
}
}
