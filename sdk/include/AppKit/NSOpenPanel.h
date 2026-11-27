/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSSavePanel.h>
@interface NSOpenPanel : NSSavePanel
+ (NSOpenPanel *)openPanel;
@property(nonatomic) BOOL canChooseFiles, canChooseDirectories, allowsMultipleSelection,
    resolvesAliases;
@property(readonly, copy) NSArray<NSURL *> *URLs;
@end
