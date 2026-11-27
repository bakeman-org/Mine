// SPDX-License-Identifier: MIT -- bounded AVC/HEVC byte format conversion.
#pragma once
#include <cstddef>
#include <cstdint>
#include <limits>
#include <vector>
#include "../../sdk/include/mine/hdr10_abi.h"
namespace mine::encode_bits {
struct NAL { const uint8_t *data;size_t size; };
inline bool annexb(const uint8_t *data,size_t size,std::vector<NAL>&out) {
    out.clear();if(!data||!size)return false;
    auto start=[&](size_t from,size_t &prefix) {
        for(size_t i=from;i+3<=size;++i) {
            if(data[i]||data[i+1])continue;
            if(data[i+2]==1){prefix=3;return i;}
            if(i+4<=size&&!data[i+2]&&data[i+3]==1){prefix=4;return i;}
        }
        return size;
    };
    size_t prefix=0,at=start(0,prefix);
    if(at==size)return false;
    for(size_t i=0;i<at;++i)if(data[i])return false;
    while(at<size) {
        size_t begin=at+prefix,nextPrefix=0,next=start(begin,nextPrefix),end=next;
        // Annex B permits trailing_zero_8bits, outside the NAL payload.
        while(end>begin&&!data[end-1])--end;
        if(end==begin)return false;
        out.push_back({data+begin,end-begin});
        at=next;prefix=nextPrefix;
    }
    return !out.empty();
}
inline void be32(std::vector<uint8_t>&out,size_t value) {
    out.push_back(uint8_t(value>>24));out.push_back(uint8_t(value>>16));
    out.push_back(uint8_t(value>>8));out.push_back(uint8_t(value));
}
inline bool avcc_config(const uint8_t *data,size_t size,std::vector<uint8_t>&out) {
    out.clear();
    if(data&&size>=7&&data[0]==1) {
        // Accept only complete SPS/PPS arrays; output uses 4-byte sample lengths.
        size_t at=6;unsigned ns=data[5]&31;if(!ns)return false;
        for(unsigned pass=0;pass<2;++pass) {
            unsigned count=pass?(at<size?data[at++]:0):ns;if(!count)return false;
            for(unsigned i=0;i<count;++i) {
                if(size-at<2)return false;size_t n=(size_t(data[at])<<8)|data[at+1];at+=2;
                if(!n||n>size-at)return false;at+=n;
            }
        }
        out.assign(data,data+size);out[4]=uint8_t((out[4]&0xfc)|3);return true;
    }
    std::vector<NAL> nals;if(!annexb(data,size,nals))return false;
    std::vector<NAL> sps,pps;
    for(auto n:nals) {
        if(n.size>65535)return false;
        if((n.data[0]&31)==7)sps.push_back(n);
        if((n.data[0]&31)==8)pps.push_back(n);
    }
    if(sps.empty()||pps.empty()||sps.size()>31||pps.size()>255||sps[0].size<4)return false;
    out={1,sps[0].data[1],sps[0].data[2],sps[0].data[3],0xff,uint8_t(0xe0|sps.size())};
    for(auto n:sps){out.push_back(uint8_t(n.size>>8));out.push_back(uint8_t(n.size));out.insert(out.end(),n.data,n.data+n.size);}
    out.push_back(uint8_t(pps.size()));
    for(auto n:pps){out.push_back(uint8_t(n.size>>8));out.push_back(uint8_t(n.size));out.insert(out.end(),n.data,n.data+n.size);}
    return true;
}
inline unsigned hevc_type(const NAL &nal) {
    return (nal.data[0] >> 1) & 63;
}
inline bool valid_hevc_nal(const NAL &nal) {
    return nal.size >= 2 && !(nal.data[0] & 0x80) && (nal.data[1] & 7);
}
inline bool pack(const std::vector<NAL> &nals,std::vector<uint8_t> &out,bool hevc) {
    for(auto nal:nals) {
        if(hevc) {
            if(!valid_hevc_nal(nal))return false;
            // hvc1 describes parameter sets in the sample description.
            if(hevc_type(nal)>=32 && hevc_type(nal)<=34)continue;
        }
        if(nal.size>UINT32_MAX-4 || out.size()>UINT32_MAX-4-nal.size)return false;
        be32(out,nal.size);
        out.insert(out.end(),nal.data,nal.data+nal.size);
    }
    return !out.empty();
}
inline bool hevc_parameter_sets(const uint8_t *data,size_t size,std::vector<uint8_t> &out) {
    out.clear();
    if(!data || !size)return false;
    std::vector<NAL> nals;
    if(data[0]==1 && size>=23) {
        size_t at=23;
        for(unsigned array=0; array<data[22]; ++array) {
            if(size-at<3)return false;
            const unsigned type=data[at++]&63;
            const unsigned count=(unsigned(data[at])<<8)|data[at+1];
            at+=2;
            for(unsigned index=0; index<count; ++index) {
                if(size-at<2)return false;
                const size_t length=(size_t(data[at])<<8)|data[at+1];
                at+=2;
                if(length<2 || length>size-at)return false;
                const NAL nal{data+at,length};
                if(hevc_type(nal)!=type)return false;
                nals.push_back(nal);
                at+=length;
            }
        }
        if(at!=size)return false;
    } else if(!annexb(data,size,nals))return false;
    unsigned types=0;
    size_t count=0;
    for(auto nal:nals) {
        if(!valid_hevc_nal(nal))return false;
        const unsigned type=hevc_type(nal);
        if(type<32 || type>34)continue;
        if(nal.size>UINT16_MAX || ++count>64)return false;
        types|=1u<<(type-32);
        be32(out,nal.size);
        out.insert(out.end(),nal.data,nal.data+nal.size);
    }
    return types==7;
}
inline bool sample(const uint8_t *data,size_t size,std::vector<uint8_t>&out,bool hevc) {
    out.clear();if(!data||!size||size>uint32_t(-1))return false;
    std::vector<NAL> nals;
    size_t at=0;bool length_valid=true;
    while(at<size) {
        if(size-at<4){length_valid=false;break;}
        size_t n=(size_t(data[at])<<24)|(size_t(data[at+1])<<16)|(size_t(data[at+2])<<8)|data[at+3];at+=4;
        if(!n||n>size-at){length_valid=false;break;}
        if(hevc) {
            const NAL nal{data+at,n};
            if(!valid_hevc_nal(nal)){length_valid=false;break;}
            nals.push_back(nal);
        }
        at+=n;
    }
    if(length_valid&&at==size){
        if(hevc){out.reserve(size);return pack(nals,out,true);}
        out.assign(data,data+size);
        return true;
    }
    if(!annexb(data,size,nals))return false;
    out.reserve(size);
    return pack(nals,out,hevc);
}
inline bool insert_hdr10(std::vector<uint8_t> &sample,const mine_hdr10_metadata &hdr) {
    if(!hdr.flags)return true;
    std::vector<uint8_t> nal{0,0,0,0,39u<<1,1}; // Prefix SEI, layer 0, temporal ID 0.
    unsigned zeroes=0;
    auto write=[&](uint8_t byte) {
        if(zeroes==2 && byte<=3) { nal.push_back(3);zeroes=0; }
        nal.push_back(byte);
        zeroes=byte?0:zeroes+1;
    };
    auto payload=[&](uint8_t type,const uint8_t *bytes,uint8_t count) {
        write(type);
        write(count);
        for(unsigned i=0;i<count;++i)write(bytes[i]);
    };
    if(hdr.flags&MINE_HDR10_MASTERING)payload(137,hdr.mastering,sizeof(hdr.mastering));
    if(hdr.flags&MINE_HDR10_CONTENT_LIGHT)payload(144,hdr.light,sizeof(hdr.light));
    write(0x80);
    nal[3]=static_cast<uint8_t>(nal.size()-4);
    if(sample.size()>UINT32_MAX-nal.size() || sample.size()<6)return false;
    // The packet is already normalized to four-byte lengths. Keep an AUD first.
    const size_t offset=((sample[4]>>1)&63)==35?4u+mine_hdr10_be32(sample.data()):0;
    if(offset>=sample.size())return false;
    sample.insert(sample.begin()+offset,nal.begin(),nal.end());
    return true;
}
}
