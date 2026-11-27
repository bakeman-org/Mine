/* SPDX-License-Identifier: MIT */
#pragma once
#import <objc/runtime.h>
#import <Foundation/Foundation.h>

/* The public collection classes have no instance storage in the Darwin ABI.
 * Only subclasses which inherit the default primitives need a secondary owner.
 * Concrete collections retain their storage inline. */
static inline id mineCollectionSubclassStorage(id collection,Class ownerClass) {
    const void *key=(const void *)ownerClass;
    id result=objc_getAssociatedObject(collection,key);
    if (!result) {
        @synchronized(collection) {
            result=objc_getAssociatedObject(collection,key);
            if (!result) {
                result=[[ownerClass alloc] init];
                objc_setAssociatedObject(collection,key,result,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [result release];
            }
        }
    }
    return result;
}
