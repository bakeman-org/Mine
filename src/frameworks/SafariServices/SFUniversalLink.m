/* SPDX-License-Identifier: MIT */
#import <SafariServices/SFUniversalLink.h>

@implementation SFUniversalLink
- (instancetype)initWithWebpageURL:(NSURL *)URL {
    (void)URL;
    // Mine has no resolver for verified app and website associations yet.
    [self release];
    return nil;
}
- (NSURL *)webpageURL { return nil; }
- (NSURL *)applicationURL { return nil; }
- (BOOL)isEnabled { return NO; }
- (void)setEnabled:(BOOL)enabled { (void)enabled; }
@end
