/* SPDX-License-Identifier: MIT */
#pragma once
#import <CoreData/CoreData.h>
__attribute__((visibility("hidden"))) void MineCDInstallAccessors(NSManagedObject *object,NSEntityDescription *entity);
__attribute__((visibility("hidden"))) BOOL MineCDAttributeUsesCopy(NSManagedObject *object,NSString *key);
