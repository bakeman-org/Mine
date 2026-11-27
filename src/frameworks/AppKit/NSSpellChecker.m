/* SPDX-License-Identifier: MIT */
#import <AppKit/NSSpellChecker.h>
#import <AppKit/NSButton.h>
#import <AppKit/NSPopover.h>
#import <AppKit/NSScrollView.h>
#import <AppKit/NSView.h>
#include <dispatch/dispatch.h>
#include <mine/spelling.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/param.h>
static NSArray *list(unsigned operation,NSString *language,NSString *word) {
    int n=mine_spelling(operation,language.UTF8String,word.UTF8String,NULL,0);
    if(n<=0 || n>16*1024*1024)return @[];
    char *bytes=malloc(n);if(!bytes)return @[];
    NSMutableArray *items=[NSMutableArray array];
    @try {
        int actual=mine_spelling(operation,language.UTF8String,word.UTF8String,bytes,n);
        if(actual<=0 || actual>n)return @[];
        for(size_t offset=0;offset<(size_t)actual && bytes[offset];) {
            const char *s=bytes+offset;size_t left=actual-offset,length=strnlen(s,left);
            if(length==left)break;
            NSString *value=[NSString stringWithUTF8String:s];if(value)[items addObject:value];
            offset+=length+1;
        }
    } @finally {free(bytes);}
    return [[items copy] autorelease];
}
static NSArray *words(NSString *string) {
    NSCharacterSet *letters=NSCharacterSet.letterCharacterSet,*marks=NSCharacterSet.nonBaseCharacterSet;
    NSMutableArray *ranges=[NSMutableArray array];NSUInteger n=string.length,at=0;
    while(at<n) {
        if(![letters characterIsMember:[string characterAtIndex:at]]){++at;continue;}
        NSUInteger start=at++;
        while(at<n) {
            unichar c=[string characterAtIndex:at];
            if([letters characterIsMember:c] || [marks characterIsMember:c]){++at;continue;}
            if((c=='\'' || c==0x2019) && at+1<n && [letters characterIsMember:[string characterAtIndex:at+1]]){++at;continue;}
            break;
        }
        [ranges addObject:[NSValue valueWithRange:NSMakeRange(start,at-start)]];
    }
    return ranges;
}

@class MineCorrectionIndicator;
@interface NSSpellChecker (MineCorrectionIndicators)
- (void)mineRemoveIndicator:(MineCorrectionIndicator *)indicator forView:(NSView *)view;
@end

@interface MineCorrectionIndicator : NSObject <NSPopoverDelegate>
- (instancetype)initWithChecker:(NSSpellChecker *)checker view:(NSView *)view
                        choices:(NSArray<NSString *> *)choices completion:(void (^)(NSString *))completion;
- (void)showInRect:(NSRect)rect;
- (void)finishWithSelection:(NSString *)selection;
@end

@implementation MineCorrectionIndicator {
    __weak NSSpellChecker *_checker;
    __weak NSView *_view;
    NSArray<NSString *> *_choices;
    void (^_completion)(NSString *);
    NSPopover *_popover;
    BOOL _finished;
}
- (instancetype)initWithChecker:(NSSpellChecker *)checker view:(NSView *)view
                        choices:(NSArray<NSString *> *)choices completion:(void (^)(NSString *))completion {
    if ((self = [super init])) {
        _checker = checker;
        _view = view;
        _choices = [choices copy];
        _completion = [completion copy];
        _popover = [NSPopover new];
        _popover.delegate = self;
        _popover.behavior = NSPopoverBehaviorTransient;
        _popover.animates = NO;
    }
    return self;
}
- (void)showInRect:(NSRect)rect {
    NSView *view = _view;
    if (!view.window) {
        [self finishWithSelection:nil];
        return;
    }

    NSMutableArray<NSButton *> *buttons = [NSMutableArray arrayWithCapacity:_choices.count];
    CGFloat width = 108;
    for (NSString *choice in _choices) {
        NSButton *button = [NSButton buttonWithTitle:choice target:self action:@selector(choose:)];
        button.tag = buttons.count;
        [button sizeToFit];
        width = MAX(width, MIN(button.frame.size.width + 18, 340));
        [buttons addObject:button];
    }
    const CGFloat rowHeight = 27;
    CGFloat height = rowHeight * buttons.count + 10;
    NSView *listView = [[[NSView alloc] initWithFrame:NSMakeRect(0, 0, width, height)] autorelease];
    for (NSButton *button in buttons) {
        button.frame = NSMakeRect(5, height - 5 - rowHeight * (button.tag + 1), width - 10, rowHeight);
        [listView addSubview:button];
    }

    NSView *content = listView;
    if (height > 240) {
        NSScrollView *scroll = [[[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, width + 16, 240)] autorelease];
        scroll.hasVerticalScroller = YES;
        scroll.documentView = listView;
        [listView scrollPoint:NSMakePoint(0, height - 240)];
        content = scroll;
    }
    NSViewController *controller = [[[NSViewController alloc] initWithNibName:nil bundle:nil] autorelease];
    controller.view = content;
    _popover.contentViewController = controller;
    [_popover showRelativeToRect:rect ofView:view preferredEdge:view.isFlipped ? NSMaxYEdge : NSMinYEdge];
    if (!_popover.isShown) [self finishWithSelection:nil];
}
- (void)choose:(NSButton *)sender {
    if (sender.tag >= 0 && (NSUInteger)sender.tag < _choices.count)
        [self finishWithSelection:_choices[(NSUInteger)sender.tag]];
}
- (void)popoverDidClose:(NSNotification *)notification {
    [self finishWithSelection:nil];
}
- (void)finishWithSelection:(NSString *)selection {
    if (_finished) return;
    _finished = YES;
    [self retain];
    @try {
        [_checker mineRemoveIndicator:self forView:_view];
        _popover.delegate = nil;
        [_popover close];
        if (_completion) _completion(selection);
    } @finally {
        [self release];
    }
}
- (void)dealloc {
    [_popover release];
    [_choices release];
    [_completion release];
    [super dealloc];
}
@end

@implementation NSSpellChecker {
    NSString *_language;
    NSMutableDictionary *_ignored;
    NSMapTable *_indicators;
}
+ (NSSpellChecker *)sharedSpellChecker {
    static NSSpellChecker *checker;@synchronized(NSSpellChecker.class){if(!checker)checker=[self new];return checker;}
}
+ (NSInteger)uniqueSpellDocumentTag { static _Atomic long tag=1;return atomic_fetch_add(&tag,1); }
- (instancetype)init {
    if((self=[super init])) {
        _ignored=[NSMutableDictionary new];
        NSArray *preferred=self.userPreferredLanguages;
        _language=[(preferred.firstObject ?: self.availableLanguages.firstObject) copy];
    }
    return self;
}
- (NSArray *)availableLanguages { return list(MINE_SPELL_LANGUAGES,nil,nil); }
- (NSArray *)userPreferredLanguages {
    NSMutableArray *available=[NSMutableArray array];
    for(NSString *lang in NSLocale.preferredLanguages)if(mine_spelling(MINE_SPELL_HAS_DICTIONARY,lang.UTF8String,NULL,NULL,0)>0)[available addObject:lang];
    return [[available copy] autorelease];
}
- (NSString *)language { @synchronized(self){return [[_language retain] autorelease];} }
- (BOOL)setLanguage:(NSString *)language {
    if(![language isKindOfClass:NSString.class] || mine_spelling(MINE_SPELL_HAS_DICTIONARY,language.UTF8String,NULL,NULL,0)<=0)return NO;
    @synchronized(self){NSString *copy=[language copy];[_language release];_language=copy;}return YES;
}
- (NSInteger)countWordsInString:(NSString *)string language:(NSString *)language {return words(string).count;}
- (NSRange)checkSpellingOfString:(NSString *)text startingAt:(NSInteger)start {
    return [self checkSpellingOfString:text startingAt:start language:self.language wrap:NO inSpellDocumentWithTag:0 wordCount:NULL];
}
- (NSRange)checkSpellingOfString:(NSString *)text startingAt:(NSInteger)start language:(NSString *)language wrap:(BOOL)wrap
          inSpellDocumentWithTag:(NSInteger)tag wordCount:(NSInteger *)count {
    NSArray *ranges=words(text);
    if(count)*count=ranges.count;
    if(start<0 || (NSUInteger)start>text.length)return NSMakeRange(NSNotFound,0);
    language=language ?: self.language;
    NSArray *ignored=[self ignoredWordsInSpellDocumentWithTag:tag];
    for(int pass=0;pass<(wrap?2:1);pass++)for(NSValue *item in ranges) {
        NSRange range=item.rangeValue;
        if((pass==0 && range.location<(NSUInteger)start)||(pass && range.location>=(NSUInteger)start))continue;
        NSString *word=[text substringWithRange:range];
        if([ignored containsObject:word] || [self hasLearnedWord:word])continue;
        if(mine_spelling(MINE_SPELL_CHECK,language.UTF8String,word.UTF8String,NULL,0)>0)return range;
    }
    return NSMakeRange(NSNotFound,0);
}
- (NSArray *)guessesForWordRange:(NSRange)range inString:(NSString *)s language:(NSString *)language inSpellDocumentWithTag:(NSInteger)tag {
    if(range.location>s.length || range.length>s.length-range.location)return nil;
    return list(MINE_SPELL_SUGGEST,language ?: self.language,[s substringWithRange:range]);
}
- (void)showCorrectionIndicatorOfType:(NSCorrectionIndicatorType)type
                         primaryString:(NSString *)primaryString
                    alternativeStrings:(NSArray<NSString *> *)alternativeStrings
                       forStringInRect:(NSRect)rect
                                  view:(NSView *)view
                     completionHandler:(void (^)(NSString *))completionHandler {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self showCorrectionIndicatorOfType:type primaryString:primaryString
                             alternativeStrings:alternativeStrings forStringInRect:rect
                                           view:view completionHandler:completionHandler];
        });
        return;
    }
    [self dismissCorrectionIndicatorForView:view];
    NSMutableOrderedSet *choices = [NSMutableOrderedSet orderedSet];
    if (primaryString.length) [choices addObject:primaryString];
    for (NSString *choice in alternativeStrings)
        if ([choice isKindOfClass:NSString.class] && choice.length) [choices addObject:choice];
    if (!view.window || !choices.count || [_indicators objectForKey:view] ||
        type < NSCorrectionIndicatorTypeDefault || type > NSCorrectionIndicatorTypeGuesses) {
        if (completionHandler) completionHandler(nil);
        return;
    }
    if (!_indicators) _indicators = [[NSMapTable weakToStrongObjectsMapTable] retain];
    MineCorrectionIndicator *indicator = [[[MineCorrectionIndicator alloc] initWithChecker:self view:view
        choices:choices.array completion:completionHandler] autorelease];
    [_indicators setObject:indicator forKey:view];
    [indicator showInRect:rect];
}
- (void)dismissCorrectionIndicatorForView:(NSView *)view {
    if (!view) return;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self dismissCorrectionIndicatorForView:view]; });
        return;
    }
    [[_indicators objectForKey:view] finishWithSelection:nil];
}
- (void)mineRemoveIndicator:(MineCorrectionIndicator *)indicator forView:(NSView *)view {
    if (view && [_indicators objectForKey:view] == indicator) [_indicators removeObjectForKey:view];
}
- (NSArray *)ignoredWordsInSpellDocumentWithTag:(NSInteger)tag { @synchronized(self){return [[[_ignored[@(tag)] allObjects] copy] autorelease] ?: @[];} }
- (void)setIgnoredWords:(NSArray *)words inSpellDocumentWithTag:(NSInteger)tag {
    @synchronized(self){_ignored[@(tag)]=[NSMutableSet setWithArray:words ?: @[]];}
}
- (void)ignoreWord:(NSString *)word inSpellDocumentWithTag:(NSInteger)tag {
    if(!word)return;@synchronized(self){NSMutableSet *set=_ignored[@(tag)];if(!set)_ignored[@(tag)]=set=[NSMutableSet set];[set addObject:word];}
}
- (void)closeSpellDocumentWithTag:(NSInteger)tag { @synchronized(self){[_ignored removeObjectForKey:@(tag)];} }
- (BOOL)hasLearnedWord:(NSString *)word {
    return [[NSUserDefaults.standardUserDefaults arrayForKey:@"MineLearnedSpellings"] containsObject:word];
}
- (void)mineStoreWord:(NSString *)word add:(BOOL)add {
    if(!word.length)return;@synchronized(self){
        NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
        NSMutableSet *set=[NSMutableSet setWithArray:[defaults arrayForKey:@"MineLearnedSpellings"] ?: @[]];
        if(add)[set addObject:word];else [set removeObject:word];
        [defaults setObject:set.allObjects forKey:@"MineLearnedSpellings"];
    }
}
- (void)learnWord:(NSString *)word { [self mineStoreWord:word add:YES]; }
- (void)unlearnWord:(NSString *)word { [self mineStoreWord:word add:NO]; }
- (void)dealloc { [_indicators release];[_language release];[_ignored release];[super dealloc]; }
@end
