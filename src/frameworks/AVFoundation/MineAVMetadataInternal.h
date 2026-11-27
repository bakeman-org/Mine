/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVMetadataItem.h>

NSArray *mineAVReadMetadata(NSURL *url, int32_t streamIndex, CMPersistentTrackID trackID);
NSArray *mineAVCommonMetadata(NSArray *items);
NSArray *mineAVMetadataFormats(NSArray *items);
NSArray *mineAVMetadataForFormat(NSArray *items, NSString *format);
NSData *mineAVIdentifierBytes(NSString *identifier, NSString **space);
NSData *mineAVBoxedMetadataDescription(CMMetadataFormatDescriptionRef format);
