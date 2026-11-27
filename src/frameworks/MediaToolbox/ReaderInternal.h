/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <MediaToolbox/MediaToolbox.h>
MTPluginByteSourceRef MineMTCreateFileByteSource(NSURL *url, int descriptor);
MTPluginFormatReaderRef MineMTCopyRegisteredReader(NSURL *url, int descriptor);
CFTypeRef MineMTCopyComponentProperty(CMBaseObjectRef object, CFStringRef key);
CFArrayRef MineMTCopyReaderTracks(MTPluginFormatReaderRef reader);
