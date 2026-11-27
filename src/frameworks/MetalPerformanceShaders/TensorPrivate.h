/* SPDX-License-Identifier: MIT -- shared own frontend admission/encoding. */
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#include <mine_tensor.h>
mine_tensor_options MineMPSOptions(MPSCNNKernel *,MTLCommandBuffer *,MPSImage *,MPSImage *,unsigned);
void MineMPSEncode(MTLCommandBuffer *,MPSImage *,MPSImage *,const mine_tensor_options *,const void *,NSUInteger);
