/* SPDX-License-Identifier: MIT -- real copied/secure-coded request values. */
#import <Foundation/Foundation.h>
@implementation NSExtensionItem {
 NSAttributedString *_title, *_text; NSArray *_attachments; NSDictionary *_info;
}
+ (BOOL)supportsSecureCoding { return YES; }
#define FIELD(type, getter, Setter, field) \
- (type)getter { return field; } \
- (void)set##Setter:(type)value { id copy=[value copy]; [field release]; field=copy; }
FIELD(NSAttributedString *, attributedTitle, AttributedTitle, _title)
FIELD(NSAttributedString *, attributedContentText, AttributedContentText, _text)
FIELD(NSArray *, attachments, Attachments, _attachments)
FIELD(NSDictionary *, userInfo, UserInfo, _info)
#undef FIELD
- (id)copyWithZone:(NSZone *)zone { NSExtensionItem *copy=[[[self class]allocWithZone:zone]init];copy.attributedTitle=_title;copy.attributedContentText=_text;copy.attachments=_attachments;copy.userInfo=_info;return copy; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_title forKey:@"title"];[coder encodeObject:_text forKey:@"text"];[coder encodeObject:_attachments forKey:@"attachments"];[coder encodeObject:_info forKey:@"userInfo"]; }
- (instancetype)initWithCoder:(NSCoder *)coder { if((self=[self init])){self.attributedTitle=[coder decodeObjectOfClass:NSAttributedString.class forKey:@"title"];self.attributedContentText=[coder decodeObjectOfClass:NSAttributedString.class forKey:@"text"];self.attachments=[coder decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class,NSData.class,NSString.class,NSURL.class,NSDictionary.class,NSNumber.class,NSNull.class,nil] forKey:@"attachments"];self.userInfo=[coder decodeObjectOfClasses:[NSSet setWithObjects:NSDictionary.class,NSArray.class,NSString.class,NSNumber.class,NSData.class,NSDate.class,NSURL.class,NSNull.class,nil] forKey:@"userInfo"];}return self; }
- (void)dealloc { [_title release];[_text release];[_attachments release];[_info release];[super dealloc]; }
@end
