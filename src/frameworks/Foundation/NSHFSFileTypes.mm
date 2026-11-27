/* SPDX-License-Identifier: MIT */
#import <Foundation/NSHFSFileTypes.h>
#import <Foundation/NSString.h>
#import <Foundation/NSPathUtilities.h>
#include <mine/file_abi.h>
#include <unicode/ucnv.h>
#include <unicode/ucnv_err.h>

uint32_t NSHFSTypeCodeFromFileType(NSString *type) {
    if (type.length != 6 || [type characterAtIndex:0] != '\'' || [type characterAtIndex:5] != '\'')
        return 0;
    UChar units[4];
    [type getCharacters:(unichar *)units range:NSMakeRange(1,4)];
    UErrorCode status = U_ZERO_ERROR;
    UConverter *converter = ucnv_open("macintosh",&status);
    if (!converter) return 0;
    ucnv_setFromUCallBack(converter,UCNV_FROM_U_CALLBACK_STOP,NULL,NULL,NULL,&status);
    char bytes[4];
    int32_t count = ucnv_fromUChars(converter,bytes,sizeof(bytes),units,4,&status);
    ucnv_close(converter);
    if (U_FAILURE(status) || count != 4) return 0;
    return (uint32_t((uint8_t)bytes[0]) << 24) | (uint32_t((uint8_t)bytes[1]) << 16) |
           (uint32_t((uint8_t)bytes[2]) << 8) | uint8_t(bytes[3]);
}

NSString *NSHFSTypeOfFile(NSString *file) {
    const char *path = file.fileSystemRepresentation;
    if (!path) return nil;
    uint8_t bytes[32];
    if (mine_file_read_attribute(path,"com.apple.FinderInfo",bytes,sizeof(bytes),1) != sizeof(bytes))
        return nil;
    uint32_t code = (uint32_t(bytes[0]) << 24) | (uint32_t(bytes[1]) << 16) |
                    (uint32_t(bytes[2]) << 8) | bytes[3];
    return NSFileTypeForHFSTypeCode(code);
}
