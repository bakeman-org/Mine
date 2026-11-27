/* SPDX-License-Identifier: MIT -- preserve non-render function creation with empty constants. */
#import <Metal/Metal.h>
#include <stdio.h>
#include <stdlib.h>
static unsigned checks;
#define CHECK(x) do {++checks;if(!(x)){fprintf(stderr,"metal_empty_constants:%d %s\n",__LINE__,#x);abort();}}while(0)
int main(int argc,char **argv) {
    CHECK(argc==2);
    @autoreleasepool {
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);
        NSData *bytes=[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];CHECK(bytes);
        dispatch_data_t input=dispatch_data_create(bytes.bytes,bytes.length,NULL,DISPATCH_DATA_DESTRUCTOR_DEFAULT);
        NSError *error=nil;id<MTLLibrary> library=[device newLibraryWithData:input error:&error];CHECK(library&&!error);dispatch_release(input);
        for(unsigned empty=0;empty<2;++empty) {
            MTLFunctionDescriptor *descriptor=[MTLFunctionDescriptor functionDescriptor];descriptor.name=@"own_compute";
            if(empty)descriptor.constantValues=[[[MTLFunctionConstantValues alloc]init]autorelease];
            id<MTLFunction> function=[library newFunctionWithDescriptor:descriptor error:&error];
            if(error)fprintf(stderr,"function: %s\n",error.description.UTF8String);
            CHECK(function&&!error&&function.functionType==MTLFunctionTypeKernel);[function release];
        }
        [library release];[device release];
    }
    printf("metal_empty_constants checks %u pass\n",checks);return 0;
}
