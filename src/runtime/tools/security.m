/* SPDX-License-Identifier: MIT -- generic keychain CLI through real SecItem APIs. */
#import <Foundation/Foundation.h>
#include <CoreFoundation/CoreFoundation.h>
#include <Security/SecItem.h>
#include <stdio.h>
#include <string.h>

static int usage(void) {
    fputs("usage: security [-i] find-generic-password [-a account] [-s service] [-l label] [-w]\n"
          "       security [-i] add-generic-password -a account -s service [-l label] [-U] -w password\n", stderr);
    return 2;
}
static int failed(OSStatus status, const char *operation) {
    fprintf(stderr, "security: keychain %s failed (%d)\n", operation, status);
    return status == errSecItemNotFound ? 44 : status == errSecDuplicateItem ? 45 : 1;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        int index = 1;
        // With an explicit command, the native tool executes it even when -i
        // is set. An interactive command loop is not implied for this case.
        while (index < argc && !strcmp(argv[index], "-i")) ++index;
        if (index >= argc) return usage();
        BOOL adding = !strcmp(argv[index], "add-generic-password");
        if (!adding && strcmp(argv[index], "find-generic-password")) return usage();
        NSString *account = nil, *service = nil, *label = nil, *password = nil;
        BOOL writePassword = NO, update = NO;
        for (++index; index < argc; ++index) {
            const char *option = argv[index];
            if (!strcmp(option, "-w") && !writePassword) {
                writePassword = YES;
                if (adding) {
                    if (++index >= argc) return usage();
                    password = [NSString stringWithUTF8String:argv[index]];
                    if (!password) return usage();
                }
            } else if (!strcmp(option, "-U") && adding && !update) {
                update = YES;
            } else if ((!strcmp(option, "-a") || !strcmp(option, "-s") || !strcmp(option, "-l")) && index + 1 < argc) {
                NSString *value = [NSString stringWithUTF8String:argv[++index]];
                if (!value) return usage();
                if (option[1] == 'a' && !account) account = value;
                else if (option[1] == 's' && !service) service = value;
                else if (option[1] == 'l' && !label) label = value;
                else return usage();
            } else return usage();
        }
        NSMutableDictionary *query = [NSMutableDictionary dictionaryWithObject:(id)kSecClassGenericPassword forKey:(id)kSecClass];
        if (account) query[(id)kSecAttrAccount] = account;
        if (service) query[(id)kSecAttrService] = service;
        if (label && !(account && service)) query[(id)kSecAttrLabel] = label;
        if (adding) {
            if (!account || !service || !password) return usage();
            NSData *bytes = [password dataUsingEncoding:NSUTF8StringEncoding];
            if (!bytes) return usage();
            OSStatus status = errSecItemNotFound;
            if (update) {
                NSMutableDictionary *updates = [NSMutableDictionary dictionaryWithObject:bytes forKey:(id)kSecValueData];
                if (label) updates[(id)kSecAttrLabel] = label;
                status = SecItemUpdate((CFDictionaryRef)query, (CFDictionaryRef)updates);
            }
            if (status == errSecItemNotFound) {
                query[(id)kSecValueData] = bytes;
                query[(id)kSecAttrLabel] = label ?: service;
                status = SecItemAdd((CFDictionaryRef)query, NULL);
            }
            return status ? failed(status, "add") : 0;
        }
        query[(id)(writePassword ? kSecReturnData : kSecReturnAttributes)] = (id)kCFBooleanTrue;
        CFTypeRef result = NULL;
        OSStatus status = SecItemCopyMatching((CFDictionaryRef)query, &result);
        if (status) return failed(status, "query");
        int failure = 0;
        if (writePassword) {
            NSData *bytes = (NSData *)result;
            if (bytes.length && fwrite(bytes.bytes, 1, bytes.length, stdout) != bytes.length) failure = 1;
            if (fputc('\n', stdout) == EOF || fflush(stdout)) failure = 1;
        } else {
            NSDictionary *attributes = (NSDictionary *)result;
            if (fprintf(stdout, "class: \"genp\"\nattributes:\n    \"acct\"=%s\n    \"svce\"=%s\n    \"labl\"=%s\n",
                [attributes[(id)kSecAttrAccount] UTF8String], [attributes[(id)kSecAttrService] UTF8String],
                [attributes[(id)kSecAttrLabel] UTF8String] ?: "") < 0) failure = 1;
        }
        if (result) CFRelease(result);
        return failure;
    }
}
