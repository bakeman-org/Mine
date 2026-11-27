/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#include <arpa/inet.h>
#include <charconv>
#include <cstring>
#include <string>
#include <string_view>

namespace mine::proxy {
inline BOOL proxyFlag(NSDictionary *settings, NSString *key) {
    id value=settings[key];
    return [value isKindOfClass:NSNumber.class] && [value boolValue];
}
inline bool addressInNetwork(std::string_view host, std::string_view network) {
    auto slash=network.find('/');
    if(slash==network.npos)return false;
    unsigned prefix;
    auto end=network.data()+network.size();
    auto parsed=std::from_chars(network.data()+slash+1,end,prefix);
    if(parsed.ec!=std::errc{} || parsed.ptr!=end)return false;
    std::string address(host), subnet(network.substr(0,slash));
    unsigned char a[16], b[16];
    int family=host.find(':')==host.npos ? AF_INET : AF_INET6;
    if(prefix>(family==AF_INET ? 32u : 128u) || inet_pton(family,address.c_str(),a)!=1 ||
       inet_pton(family,subnet.c_str(),b)!=1)return false;
    const unsigned bytes=prefix/8, bits=prefix%8;
    return !memcmp(a,b,bytes) && (!bits || ((a[bytes]^b[bytes])>>(8-bits))==0);
}
inline bool bypassProxy(NSDictionary *settings, NSString *host) {
    if(proxyFlag(settings,@"ExcludeSimpleHostnames") && ![host containsString:@"."] &&
       ![host containsString:@":"])return true;
    NSArray *exceptions=settings[@"ExceptionsList"];
    if(![exceptions isKindOfClass:NSArray.class])return false;
    for(NSString *entry in exceptions) {
        if(![entry isKindOfClass:NSString.class] || !entry.length)continue;
        NSString *pattern=entry.lowercaseString;
        if([pattern isEqual:@"*"] || [pattern isEqual:host])return true;
        if([pattern hasPrefix:@"*."] && [host hasSuffix:[pattern substringFromIndex:1]])return true;
        if(addressInNetwork(host.UTF8String,pattern.UTF8String))return true;
    }
    return false;
}
}
