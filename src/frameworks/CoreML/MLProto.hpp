// SPDX-License-Identifier: MIT -- own bounds-checked protobuf wire reader, public BSD Core ML schema.
#pragma once
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>
#include <map>
#include <stdexcept>
#include <limits>
namespace mine { namespace ml {
struct Error:std::runtime_error {enum Kind{Format,Unsupported,Input,Execution};Kind kind;Error(Kind k,const std::string&s):std::runtime_error(s),kind(k){}};
inline void require(bool ok,const std::string&s,Error::Kind k=Error::Format){if(!ok)throw Error(k,s);}
struct Span {const uint8_t*data=nullptr;size_t size=0;};
inline uint64_t varint(Span b,size_t&i){uint64_t x=0;for(unsigned k=0;k<10;k++){require(i<b.size,"Truncated protobuf varint");uint8_t c=b.data[i++];require(k!=9||(c&254)==0,"Protobuf varint overflow");x|=uint64_t(c&127)<<(7*k);if(!(c&128))return x;}throw Error(Error::Format,"Protobuf varint overflow");}
struct Field {unsigned wire=0;uint64_t integer=0;Span bytes;};
struct Message {
    std::map<unsigned,std::vector<Field>> fields;
    Message()=default;
    explicit Message(Span b){size_t i=0;while(i<b.size){uint64_t key=varint(b,i);require(key>>3>0&&key>>3<=0x1fffffff,"Invalid protobuf field tag");Field f;f.wire=key&7;
        if(f.wire==0)f.integer=varint(b,i);
        else if(f.wire==1||f.wire==5){size_t n=f.wire==1?8:4;require(n<=b.size-i,"Truncated protobuf fixed value");for(size_t j=0;j<n;j++)f.integer|=uint64_t(b.data[i+j])<<(j*8);i+=n;}
        else if(f.wire==2){uint64_t n=varint(b,i);require(n<=b.size-i,"Truncated protobuf bytes");f.bytes={b.data+i,size_t(n)};i+=size_t(n);}
        else throw Error(Error::Format,"Unsupported protobuf group/wire encoding");
        fields[unsigned(key>>3)].push_back(f);
    }}
    bool has(unsigned k)const{return fields.find(k)!=fields.end();}
    const std::vector<Field>&all(unsigned k)const{static const std::vector<Field>empty;auto i=fields.find(k);return i==fields.end()?empty:i->second;}
    const Field*last(unsigned k)const{auto&i=all(k);return i.empty()?nullptr:&i.back();}
    uint64_t number(unsigned k,uint64_t fallback=0)const{auto*f=last(k);if(!f)return fallback;require(f->wire==0,"Protobuf integer field has wrong wire type");return f->integer;}
    Span bytes(unsigned k)const{auto*f=last(k);if(!f)return{};require(f->wire==2,"Protobuf bytes field has wrong wire type");return f->bytes;}
    Message message(unsigned k)const{return Message(bytes(k));}
    std::string string(unsigned k)const{auto b=bytes(k);return b.size?std::string((const char*)b.data,b.size):std::string();}
    std::vector<uint64_t>numbers(unsigned k)const{std::vector<uint64_t>r;for(auto&f:all(k)){if(f.wire==0)r.push_back(f.integer);else if(f.wire==2){size_t i=0;while(i<f.bytes.size)r.push_back(varint(f.bytes,i));}else require(false,"Packed integer field has wrong wire type");}return r;}
    float real(unsigned k,float fallback=0)const{auto*f=last(k);if(!f)return fallback;require(f->wire==5,"Protobuf float field has wrong wire type");uint32_t b=uint32_t(f->integer);float x;memcpy(&x,&b,4);return x;}
};
inline std::vector<int64_t>signedNumbers(const Message&m,unsigned k){auto values=m.numbers(k);return{values.begin(),values.end()};}
inline std::string identifier(const Message&m,unsigned k){std::string s=m.string(k);require(!s.empty()&&s.find('\0')==std::string::npos,"Missing or NUL-containing tensor/feature name");return s;}
inline float unhalf(uint16_t h){uint32_t sign=uint32_t(h&0x8000)<<16,exp=(h>>10)&31,m=h&1023,b;if(exp==31)b=sign|0x7f800000|(m<<13);else if(exp){b=sign|((exp+112)<<23)|(m<<13);}else if(!m)b=sign;else{int e=-14;while(!(m&1024)){m<<=1;e--;}b=sign|uint32_t(e+127)<<23|(m&1023)<<13;}float x;memcpy(&x,&b,4);return x;}
inline std::vector<float>weights(const Message&m){
    require(!m.has(30)&&!m.has(31)&&!m.has(40),"Quantized neural-network weights are unsupported",Error::Unsupported);
    require(!(m.has(1)&&m.has(2)),"Ambiguous float32/float16 weights");std::vector<float>out;
    for(auto&f:m.all(1)){if(f.wire==5){uint32_t b=uint32_t(f.integer);float x;memcpy(&x,&b,4);out.push_back(x);}else{require(f.wire==2&&f.bytes.size%4==0,"Malformed packed float32 weights");for(size_t i=0;i<f.bytes.size;i+=4){uint32_t b=uint32_t(f.bytes.data[i])|uint32_t(f.bytes.data[i+1])<<8|uint32_t(f.bytes.data[i+2])<<16|uint32_t(f.bytes.data[i+3])<<24;float x;memcpy(&x,&b,4);out.push_back(x);}}}
    for(auto&f:m.all(2)){require(f.wire==2&&f.bytes.size%2==0,"Malformed float16 weights");for(size_t i=0;i<f.bytes.size;i+=2)out.push_back(unhalf(uint16_t(f.bytes.data[i])|uint16_t(f.bytes.data[i+1])<<8));}return out;
}
using Shape=std::vector<int64_t>;
inline size_t elements(const Shape&s){size_t n=1;for(auto x:s){require(x>0&&uint64_t(x)<=std::numeric_limits<size_t>::max()/sizeof(float)/n,"Invalid/overflowing tensor shape",Error::Input);n*=size_t(x);}return n;}
inline int axis(int64_t a,size_t rank){if(a<0)a+=int64_t(rank);require(a>=0&&uint64_t(a)<rank,"Tensor axis outside rank",Error::Input);return int(a);}
}}
