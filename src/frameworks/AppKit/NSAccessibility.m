/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import <objc/runtime.h>
static char overrideKey,elementKey,titleKey;
// Keep an explicit participation value separate from the class's legacy
// default. This lets existing subclasses keep their accessibilityIsIgnored
// implementation until an application supplies the modern property.
static NSNumber *elementOverride(id element) {
    return objc_getAssociatedObject(element,&elementKey);
}
static void setElementOverride(id element,BOOL participates) {
    objc_setAssociatedObject(element,&elementKey,@(!!participates),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void setTitleOverride(id element,NSString *title) {
    objc_setAssociatedObject(element,&titleKey,title,OBJC_ASSOCIATION_COPY_NONATOMIC);
}
@implementation NSObject (NSAccessibilityOverrides)
- (BOOL)accessibilitySetOverrideValue:(id)value forAttribute:(NSString *)attribute {
    if(![attribute isKindOfClass:NSString.class] || !attribute.length ||
        ![self respondsToSelector:@selector(accessibilityAttributeValue:)] ||
        ![self respondsToSelector:@selector(accessibilityAttributeNames)])return NO;
    if([self respondsToSelector:@selector(isAccessibilityElement)] ?
       ![(id<NSAccessibility>)self isAccessibilityElement] :
       ([self respondsToSelector:@selector(accessibilityIsIgnored)] && [(id<NSAccessibility>)self accessibilityIsIgnored]))return NO;
    @synchronized(self){
        NSMutableDictionary *values=objc_getAssociatedObject(self,&overrideKey);
        if(!values && value){values=[NSMutableDictionary dictionary];objc_setAssociatedObject(self,&overrideKey,values,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
        if(value)values[attribute]=value;else [values removeObjectForKey:attribute];
    }
    return YES;
}
@end
// Native overrides are outside the legacy protocol getters. A platform adapter
// must resolve them before asking the underlying object for its normal value.
id mineAccessibilityResolvedValue(id element,NSString *attribute) {
    id value=nil;
    @synchronized(element){value=[[objc_getAssociatedObject(element,&overrideKey) objectForKey:attribute] retain];}
    if(value)return [value autorelease];
    return [element respondsToSelector:@selector(accessibilityAttributeValue:)] ? [element accessibilityAttributeValue:attribute] : nil;
}
@implementation NSCell (MineAccessibilityReadOnly)
- (BOOL)isAccessibilityElement { NSNumber *value=elementOverride(self);return value ? value.boolValue : !self.accessibilityIsIgnored; }
- (void)setAccessibilityElement:(BOOL)value { setElementOverride(self,value); }
- (NSString *)accessibilityTitle {
    NSString *title=objc_getAssociatedObject(self,&titleKey);
    if(title)return title;
    return [self isKindOfClass:NSButtonCell.class] ? [(NSButtonCell *)self title] : self.stringValue;
}
- (void)setAccessibilityTitle:(NSString *)title { setTitleOverride(self,title); }
- (id)accessibilityParent { return self.controlView; }
- (NSArray *)accessibilityAttributeNames { return @[@"AXRole",@"AXTitle",@"AXValue",@"AXEnabled",@"AXDescription",@"AXParent"]; }
- (id)accessibilityAttributeValue:(NSString *)attribute {
    NSButtonCell *button=[self isKindOfClass:NSButtonCell.class] ? (id)self : nil;
    if([attribute isEqual:@"AXRole"]){
        if(button)return button.buttonType==NSButtonTypeSwitch ? @"AXCheckBox" : button.buttonType==NSButtonTypeRadio ? @"AXRadioButton" : @"AXButton";
        return @"AXUnknown";
    }
    if([attribute isEqual:@"AXTitle"])return self.accessibilityTitle;
    if([attribute isEqual:@"AXValue"])return button ? @(button.state) : self.objectValue;
    if([attribute isEqual:@"AXEnabled"])return @(self.enabled);
    if([attribute isEqual:@"AXParent"])return self.accessibilityParent;
    return nil;
}
- (BOOL)accessibilityIsAttributeSettable:(NSString *)attribute { return NO; }
- (BOOL)accessibilityIsIgnored { NSNumber *value=elementOverride(self);return value ? !value.boolValue : [self isKindOfClass:NSSegmentedCell.class]; }
@end
@implementation NSView (MineAccessibilityReadOnly)
static char viewHelpKey,viewLabelKey,viewIdentifierKey;
- (BOOL)isAccessibilityElement { NSNumber *value=elementOverride(self);return value ? value.boolValue : !self.accessibilityIsIgnored; }
- (void)setAccessibilityElement:(BOOL)value { setElementOverride(self,value); }
- (NSString *)accessibilityTitle {
    NSString *title=objc_getAssociatedObject(self,&titleKey);
    if(title)return title;
    return [self isKindOfClass:NSControl.class] ? [(NSControl *)self cell].accessibilityTitle : nil;
}
- (void)setAccessibilityTitle:(NSString *)title { setTitleOverride(self,title); }
- (NSString *)accessibilityHelp { return objc_getAssociatedObject(self,&viewHelpKey) ?: self.toolTip; }
- (void)setAccessibilityHelp:(NSString *)value { objc_setAssociatedObject(self,&viewHelpKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityLabel { return objc_getAssociatedObject(self,&viewLabelKey); }
- (void)setAccessibilityLabel:(NSString *)value { objc_setAssociatedObject(self,&viewLabelKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSString *)accessibilityIdentifier { return objc_getAssociatedObject(self,&viewIdentifierKey) ?: self.identifier; }
- (void)setAccessibilityIdentifier:(NSString *)value { objc_setAssociatedObject(self,&viewIdentifierKey,value,OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (NSArray *)accessibilityAttributeNames { return @[@"AXRole",@"AXTitle",@"AXChildren",@"AXDescription",@"AXHelp",@"AXIdentifier"]; }
- (id)accessibilityAttributeValue:(NSString *)attribute {
    if([attribute isEqual:@"AXRole"])return @"AXGroup";
    if([attribute isEqual:@"AXTitle"])return self.accessibilityTitle;
    if([attribute isEqual:@"AXChildren"])return self.subviews;
    if([attribute isEqual:@"AXDescription"])return self.accessibilityLabel ?: self.toolTip;
    if([attribute isEqual:@"AXHelp"])return self.accessibilityHelp;
    if([attribute isEqual:@"AXIdentifier"])return self.accessibilityIdentifier;
    return nil;
}
- (BOOL)accessibilityIsAttributeSettable:(NSString *)attribute { return NO; }
- (BOOL)accessibilityIsIgnored { NSNumber *value=elementOverride(self);return value ? !value.boolValue : [self isKindOfClass:NSControl.class]; }
@end
@implementation NSWindow (MineAccessibilityReadOnly)
- (BOOL)isAccessibilityElement { NSNumber *value=elementOverride(self);return value ? value.boolValue : !self.accessibilityIsIgnored; }
- (void)setAccessibilityElement:(BOOL)value { setElementOverride(self,value); }
- (NSString *)accessibilityTitle { return objc_getAssociatedObject(self,&titleKey) ?: self.title; }
- (void)setAccessibilityTitle:(NSString *)title { setTitleOverride(self,title); }
- (NSArray *)accessibilityAttributeNames { return @[@"AXRole",@"AXTitle",@"AXChildren"]; }
- (id)accessibilityAttributeValue:(NSString *)attribute {
    if([attribute isEqual:@"AXRole"])return @"AXWindow";
    if([attribute isEqual:@"AXTitle"])return self.accessibilityTitle;
    if([attribute isEqual:@"AXChildren"])return self.contentView ? @[self.contentView] : @[];
    return nil;
}
- (BOOL)accessibilityIsAttributeSettable:(NSString *)attribute { return NO; }
- (BOOL)accessibilityIsIgnored { NSNumber *value=elementOverride(self);return value ? !value.boolValue : NO; }
@end
