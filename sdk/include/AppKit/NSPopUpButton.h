/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSButton.h>
#import <AppKit/NSMenu.h>
FOUNDATION_EXPORT NSNotificationName const NSPopUpButtonWillPopUpNotification;
FOUNDATION_EXPORT NSNotificationName const NSPopUpButtonCellWillPopUpNotification;
typedef NSUInteger NSPopUpArrowPosition;
enum { NSPopUpNoArrow, NSPopUpArrowAtCenter, NSPopUpArrowAtBottom };
#define MINE_POPUP_API                                                                             \
    @property(nonatomic) BOOL pullsDown, autoenablesItems;                                         \
    @property(nonatomic) NSRectEdge preferredEdge;                                                  \
    @property(readonly, copy) NSArray<NSMenuItem *> *itemArray;                                    \
    @property(readonly, copy) NSArray<NSString *> *itemTitles;                                     \
    @property(readonly) NSInteger numberOfItems, indexOfSelectedItem, selectedTag;                 \
    @property(readonly, retain) NSMenuItem *selectedItem, *lastItem;                               \
    @property(readonly, copy) NSString *titleOfSelectedItem;                                       \
    -(void)addItemWithTitle : (NSString *)title;                                                   \
    -(void)addItemsWithTitles : (NSArray<NSString *> *)titles;                                     \
    -(void)insertItemWithTitle : (NSString *)title atIndex : (NSInteger)index;                     \
    -(void)removeAllItems;                                                                         \
    -(void)removeItemAtIndex : (NSInteger)index;                                                   \
    -(void)removeItemWithTitle : (NSString *)title;                                                \
    -(NSMenuItem *)itemAtIndex : (NSInteger)index;                                                 \
    -(NSString *)itemTitleAtIndex : (NSInteger)index;                                              \
    -(NSMenuItem *)itemWithTitle : (NSString *)title;                                              \
    -(NSInteger)indexOfItemWithTitle : (NSString *)title;                                          \
    -(NSInteger)indexOfItem : (NSMenuItem *)item;                                                  \
    -(NSInteger)indexOfItemWithTag : (NSInteger)tag;                                               \
    -(void)selectItem : (NSMenuItem *)item;                                                        \
    -(void)selectItemAtIndex : (NSInteger)index;                                                   \
    -(void)selectItemWithTitle : (NSString *)title;                                                \
    -(BOOL)selectItemWithTag : (NSInteger)tag;                                                     \
    -(void)synchronizeTitleAndSelectedItem;
@interface NSPopUpButtonCell : NSButtonCell
@property(nonatomic) BOOL usesItemFromMenu, altersStateOfSelectedItem;
@property(nonatomic,retain) NSMenuItem *menuItem;
@property(nonatomic) NSPopUpArrowPosition arrowPosition;
@property(nonatomic, retain) NSMenu *menu;
- (instancetype)initTextCell:(NSString *)text pullsDown:(BOOL)pullsDown;
MINE_POPUP_API
@end
@interface NSPopUpButton : NSButton
- (instancetype)initWithFrame:(NSRect)frame pullsDown:(BOOL)pullsDown;
MINE_POPUP_API
@end
#undef MINE_POPUP_API
