/* SPDX-License-Identifier: MIT -- existing source-built libz supplies the codec. */
#import <Foundation/Foundation.h>
#import <ComputeZlib.h>
#include <zlib.h>
NSData *mine_compute_zlib_compress(NSData *data,NSError **error) {
 if(error)*error=nil;
 if(!data)return nil;
 uLongf capacity=compressBound(data.length);
 NSMutableData *output=[NSMutableData dataWithLength:capacity];
 int result=compress2(output.mutableBytes,&capacity,data.bytes,data.length,Z_DEFAULT_COMPRESSION);
 if(result!=Z_OK){if(error)*error=[NSError errorWithDomain:@"MineComputeZlib" code:result userInfo:nil];return nil;}
 output.length=capacity;return output;
}
