/* SPDX-License-Identifier: MIT */
#pragma once
#import <CoreMedia/CoreMedia.h>

void mineCMSampleBufferObserveDataReady(CMSampleBufferRef sample,void (^handler)(OSStatus));
