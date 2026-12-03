/* SPDX-License-Identifier: MIT -- independently defined public property/domain key objects.
 * String values checked against pinned Apache-2.0/RLE swift-corelibs-foundation metadata.
 * The existence of a key does not implement its consuming URL/preference API.
 */
#import <CoreFoundation/CoreFoundation.h>
#import <Foundation/NSString.h>
CFStringRef const kCFPreferencesAnyApplication=(CFStringRef)@"kCFPreferencesAnyApplication";
CFStringRef const kCFPreferencesAnyUser=(CFStringRef)@"kCFPreferencesAnyUser";
CFStringRef const kCFPreferencesCurrentHost=(CFStringRef)@"kCFPreferencesCurrentHost";
CFStringRef const kCFURLIsAliasFileKey=(CFStringRef)@"NSURLIsAliasFileKey";
CFStringRef const NSURLContentTypeKey=(CFStringRef)@"NSURLContentTypeKey";
CFStringRef const kCFURLIsHiddenKey=(CFStringRef)@"NSURLIsHiddenKey";
CFStringRef const kCFURLIsPackageKey=(CFStringRef)@"NSURLIsPackageKey";
CFStringRef const kCFURLLocalizedNameKey=(CFStringRef)@"NSURLLocalizedNameKey";
CFStringRef const kCFURLNameKey=(CFStringRef)@"NSURLNameKey";
CFStringRef const kCFURLVolumeAvailableCapacityKey=(CFStringRef)@"NSURLVolumeAvailableCapacityKey";
CFStringRef const kCFURLVolumeTotalCapacityKey=(CFStringRef)@"NSURLVolumeTotalCapacityKey";
CFStringRef const kCFURLVolumeURLKey=(CFStringRef)@"NSURLVolumeURLKey";
CFStringRef const NSURLQuarantinePropertiesKey=(CFStringRef)@"NSURLQuarantinePropertiesKey";
CFStringRef const kCFURLVolumeAvailableCapacityForImportantUsageKey=(CFStringRef)@"NSURLVolumeAvailableCapacityForImportantUsageKey";
CFStringRef const kCFURLVolumeAvailableCapacityForOpportunisticUsageKey=(CFStringRef)@"NSURLVolumeAvailableCapacityForOpportunisticUsageKey";
CFStringRef const kCFURLVolumeCreationDateKey=(CFStringRef)@"NSURLVolumeCreationDateKey";
CFStringRef const kCFURLVolumeIdentifierKey=(CFStringRef)@"NSURLVolumeIdentifierKey";
CFStringRef const kCFURLVolumeIsBrowsableKey=(CFStringRef)@"NSURLVolumeIsBrowsableKey";
CFStringRef const kCFURLVolumeIsEjectableKey=(CFStringRef)@"NSURLVolumeIsEjectableKey";
CFStringRef const kCFURLVolumeIsInternalKey=(CFStringRef)@"NSURLVolumeIsInternalKey";
CFStringRef const kCFURLVolumeIsLocalKey=(CFStringRef)@"NSURLVolumeIsLocalKey";
CFStringRef const kCFURLVolumeIsRemovableKey=(CFStringRef)@"NSURLVolumeIsRemovableKey";
CFStringRef const kCFURLVolumeLocalizedFormatDescriptionKey=(CFStringRef)@"NSURLVolumeLocalizedFormatDescriptionKey";
CFStringRef const kCFURLVolumeMaximumFileSizeKey=(CFStringRef)@"NSURLVolumeMaximumFileSizeKey";
CFStringRef const kCFURLVolumeNameKey=(CFStringRef)@"NSURLVolumeNameKey";
CFStringRef const kCFURLVolumeSupportsCasePreservedNamesKey=(CFStringRef)@"NSURLVolumeSupportsCasePreservedNamesKey";
CFStringRef const kCFURLVolumeSupportsCaseSensitiveNamesKey=(CFStringRef)@"NSURLVolumeSupportsCaseSensitiveNamesKey";
CFStringRef const kCFURLVolumeSupportsCompressionKey=(CFStringRef)@"NSURLVolumeSupportsCompressionKey";
CFStringRef const kCFURLVolumeSupportsExclusiveLocksKey=(CFStringRef)@"NSURLVolumeSupportsExclusiveLocksKey";
CFStringRef const kCFURLVolumeSupportsFileProtectionKey=(CFStringRef)@"NSURLVolumeSupportsFileProtectionKey";
CFStringRef const kCFURLVolumeSupportsPersistentOwnershipKey=(CFStringRef)@"NSURLVolumeSupportsPersistentOwnershipKey";
CFStringRef const kCFURLVolumeSupportsRootDirectoryDatesKey=(CFStringRef)@"NSURLVolumeSupportsRootDirectoryDatesKey";
CFStringRef const kCFURLVolumeSupportsVolumeDatesKey=(CFStringRef)@"NSURLVolumeSupportsVolumeDatesKey";
CFStringRef const kCFURLVolumeTotalFileCountKey=(CFStringRef)@"NSURLVolumeTotalFileCountKey";
CFStringRef const kCFURLVolumeUUIDStringKey=(CFStringRef)@"NSURLVolumeUUIDStringKey";
CFStringRef const kCFURLFileExistsKey=(CFStringRef)@"NSURLFileExistsKey";
CFStringRef const kCFURLIsDirectoryKey=(CFStringRef)@"NSURLIsDirectoryKey";
CFStringRef const kCFURLFileSizeKey=(CFStringRef)@"NSURLFileSizeKey";
CFStringRef const kCFURLIsRegularFileKey=(CFStringRef)@"NSURLIsRegularFileKey";
CFStringRef const kCFURLIsSymbolicLinkKey=(CFStringRef)@"NSURLIsSymbolicLinkKey";

/* Public nonlocalized description key; not NSLocalizedDescriptionKey. */
CFStringRef const kCFErrorDescriptionKey=CFSTR("NSDescription");
