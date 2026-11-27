/* SPDX-License-Identifier: MIT
 * Plane views over Mine-owned CV storage. CFRetain/CFRelease work on the real
 * surface object; this subset provides no cross-process handles or dma-bufs.
 */
#include <IOSurface/IOSurface.h>
#include <mine/pixel_abi.h>
static int plane(IOSurfaceRef surface,size_t index,mine_cv_plane *out) {
    return index>UINT32_MAX?-1:mine_cv_surface_get_plane(surface,(uint32_t)index,out);
}
size_t IOSurfaceGetWidthOfPlane(IOSurfaceRef surface,size_t index) {
    mine_cv_plane p;return plane(surface,index,&p)?0:p.width;
}
size_t IOSurfaceGetHeightOfPlane(IOSurfaceRef surface,size_t index) {
    mine_cv_plane p;return plane(surface,index,&p)?0:p.height;
}
size_t IOSurfaceGetBytesPerRowOfPlane(IOSurfaceRef surface,size_t index) {
    mine_cv_plane p;return plane(surface,index,&p)?0:p.bytes_per_row;
}
size_t IOSurfaceGetBytesPerElementOfPlane(IOSurfaceRef surface,size_t index) {
    mine_cv_plane p;return plane(surface,index,&p)?0:p.bytes_per_element;
}
void *IOSurfaceGetBaseAddressOfPlane(IOSurfaceRef surface,size_t index) {
    mine_cv_plane p;return plane(surface,index,&p)?NULL:(void *)p.data;
}
size_t IOSurfaceGetPlaneCount(IOSurfaceRef surface) { mine_cv_plane p;return plane(surface,0,&p)?0:2; }
size_t IOSurfaceGetWidth(IOSurfaceRef surface) { return IOSurfaceGetWidthOfPlane(surface,0); }
size_t IOSurfaceGetHeight(IOSurfaceRef surface) { return IOSurfaceGetHeightOfPlane(surface,0); }
size_t IOSurfaceGetBytesPerRow(IOSurfaceRef surface) { return IOSurfaceGetBytesPerRowOfPlane(surface,0); }
size_t IOSurfaceGetBytesPerElement(IOSurfaceRef surface) { return IOSurfaceGetBytesPerElementOfPlane(surface,0); }
size_t IOSurfaceGetAllocSize(IOSurfaceRef surface) {
    size_t size=0;for(size_t i=0;i<IOSurfaceGetPlaneCount(surface);i++)size+=IOSurfaceGetBytesPerRowOfPlane(surface,i)*IOSurfaceGetHeightOfPlane(surface,i);return size;
}
uint32_t IOSurfaceGetPixelFormat(IOSurfaceRef surface) { mine_cv_plane p;return plane(surface,0,&p)?0:p.pixel_format; }
void *IOSurfaceGetBaseAddress(IOSurfaceRef surface) { return IOSurfaceGetBaseAddressOfPlane(surface,0); }
