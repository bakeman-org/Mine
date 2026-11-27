/* SPDX-License-Identifier: MIT */
#pragma once
#include <ImageIO/CGImageMetadata.h>

/* The source owns the newly collected metadata and publishes it read-only. */
CGImageMetadataRef mineImageMetadataMakeImmutable(CGMutableImageMetadataRef);
