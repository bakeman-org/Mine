/* SPDX-License-Identifier: MIT -- shared model state and platform layout operations. */
#pragma once
#import <Foundation/NSLayoutConstraint.h>
@interface NSLayoutConstraint () {
@package
    __weak id _first, _second, _installed;
    NSString *_symbolicConstant;
}
@end
@interface NSLayoutAnchor () {
@package
    __weak id _view;
    NSLayoutAttribute _attribute;
}
@end
typedef struct {
    BOOL (*validItem)(id item);
    id (*parentItem)(id item);
    id (*owner)(NSLayoutConstraint *constraint);
    void (*setActive)(NSLayoutConstraint *constraint, BOOL active);
    void (*didChange)(NSLayoutConstraint *constraint);
    CGFloat (*symbolicConstant)(NSLayoutConstraint *constraint, NSString *symbol);
    id (*animator)(NSLayoutConstraint *constraint);
} MineLayoutCallbacks;
#ifdef __cplusplus
extern "C" {
#endif
void mine_layout_set_callbacks(const MineLayoutCallbacks *callbacks);
const MineLayoutCallbacks *mine_layout_callbacks(void);
id mine_layout_installed_owner(NSLayoutConstraint *constraint);
void mine_layout_set_installed_owner(NSLayoutConstraint *constraint, id owner);
NSLayoutAnchor *mine_layout_create_anchor(id item, NSLayoutAttribute attribute);
BOOL mine_layout_valid_item(id item);
id mine_layout_parent_item(id item);
#ifdef __cplusplus
}
#endif
