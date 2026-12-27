#pragma once
#include <cstdint>
#include <cstring>
#include <string>
namespace localpm {
struct Image {
    const uint8_t *p;
    size_t size;
    uint32_t be(size_t i) const {
        return uint32_t(p[i])<<24 | uint32_t(p[i+1])<<16 | uint32_t(p[i+2])<<8 | p[i+3];
    }
    uint32_t le(size_t i) const {
        return uint32_t(p[i+3])<<24 | uint32_t(p[i+2])<<16 | uint32_t(p[i+1])<<8 | p[i];
    }
    uint64_t wide(size_t i) const {return uint64_t(be(i))<<32 | be(i+4);}
    // FAT_MAGIC and FAT_MAGIC_64 use big endian offsets.
    Image arm64()const{
        if(size<8)return {};
        if(be(0)!=0xcafebabe && be(0)!=0xcafebabf)return *this;
        size_t stride=be(0)==0xcafebabe?20:32;
        size_t count=be(4);
        if(count>(size-8)/stride)return {};
        for(size_t i=8;i<8+stride*count;i+=stride){
            if(be(i)!=0x0100000c || (be(i+4)&0xffffff)!=0)continue;
            uint64_t off=stride==20?be(i+8):wide(i+8);
            uint64_t len=stride==20?be(i+12):wide(i+16);
            if(off<8+count*stride || off>size || len>size-off)return {};
            return {p+off,size_t(len)};
        }
        return {};
    }
    bool iosFramework(const std::string &name)const{
        if(size<32 || le(0)!=0xfeedfacf || le(4)!=0x0100000c || (le(8)&0xffffff)!=0 ||
           le(12)!=6 || le(20)>size-32)return false;
        size_t cursor=32,end=32+size_t(le(20));
        bool platform=false,id=false;
        std::string expected="@rpath/"+name+".framework/"+name;
        for(uint32_t n=le(16);n;n--){
            if(end-cursor<8)return false;
            uint32_t cmd=le(cursor),len=le(cursor+4);
            if(len<8 || len>end-cursor || len%8)return false;
            if(cmd==0x32 || cmd==0x25){
                if(platform || len<(cmd==0x32?24u:16u) || (cmd==0x32 && le(cursor+8)!=2))return false;
                platform=true;
            }
            if(cmd==0xd){
                if(len<24 || id)return false;
                uint32_t pos=le(cursor+8);
                if(pos<24 || pos>=len || expected.size()>=len-pos ||
                    memcmp(p+cursor+pos,expected.c_str(),expected.size()+1))return false;
                id=true;
            }
            cursor+=len;
        }
        return cursor==end && id && platform;
    }
};
}
