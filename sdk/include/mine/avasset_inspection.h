/* SPDX-License-Identifier: MIT -- internal AVFoundation track inventory. */
#pragma once
#import <AVFoundation/AVAsset.h>

typedef enum {
    MineAVAssetTrackInventoryUnclassified,
    MineAVAssetTrackInventoryOrdinaryMovie,
} MineAVAssetTrackInventory;

@interface AVURLAsset (MineTrackInventory)
- (MineAVAssetTrackInventory)mineTrackInventory;
@end
