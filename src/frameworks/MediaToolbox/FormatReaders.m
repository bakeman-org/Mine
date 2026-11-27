/* SPDX-License-Identifier: MIT */
#import <MediaToolbox/MediaToolbox.h>
#import "../CoreMedia/MediaPlugins.h"

static CFStringRef fourcc_name(uint32_t code) {
    char bytes[5]={(char)(code>>24),(char)(code>>16),(char)(code>>8),(char)code,0};
    for(int i=0;i<4;i++) if(bytes[i]<' ' || bytes[i]>'~') bytes[i]='?';
    return CFStringCreateWithCString(NULL, bytes, kCFStringEncodingASCII);
}
CFStringRef MTCopyLocalizedNameForMediaType(uint32_t type) { return fourcc_name(type); }
CFStringRef MTCopyLocalizedNameForMediaSubType(uint32_t type, uint32_t subtype) {
    (void)type;
    return fourcc_name(subtype);
}
void MTRegisterPluginFormatReaderBundleDirectory(CFURLRef directory) {
    MineCMRegisterMediaPluginDirectory(MineCMFormatReaderClass, (NSURL *)directory);
}
void MTRegisterProfessionalVideoWorkflowFormatReaders(void) {
    MineCMRegisterProfessionalMediaPlugins(MineCMFormatReaderClass, @"FormatReaders");
}
