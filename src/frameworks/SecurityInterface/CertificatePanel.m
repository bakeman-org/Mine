/* SPDX-License-Identifier: MIT */
#import <SecurityInterface/SFCertificatePanel.h>
#import <Security/Security.h>
#include <CommonCrypto/CommonDigest.h>

@implementation SFCertificatePanel
+ (instancetype)sharedCertificatePanel {
    static SFCertificatePanel *panel;@synchronized(self) {if(!panel)panel=[self new];}return panel;
}
- (void)setPolicies:(NSArray *)value {
    NSArray *array=[(id)value isKindOfClass:NSArray.class] ? [value copy] :
        value ? [[NSArray alloc] initWithObjects:(id)value,nil] : nil;
    [_policies release];_policies=array;
}
- (void)dealloc {[_policies release];[_defaultButtonTitle release];[_alternateButtonTitle release];[super dealloc];}
- (NSAlert *)alertForTrust:(SecTrustRef)trust certificates:(NSArray *)list group:(BOOL)group {
    NSAlert *panel=[[[NSAlert alloc] init] autorelease];
    panel.messageText=group ? @"Certificate chain" : @"Certificate";
    NSMutableArray *sections=[NSMutableArray array];
    if (trust) {
        CFErrorRef err=NULL;
        if (SecTrustEvaluateWithError(trust,&err)) [sections addObject:@"This certificate is trusted for the selected policy."];
        else if (err) {[sections addObject:[(NSError *)err localizedDescription]];CFRelease(err);}
        NSMutableArray *certificates=[NSMutableArray array];
        for (CFIndex i=0;i<SecTrustGetCertificateCount(trust);i++) {
            SecCertificateRef cert=SecTrustGetCertificateAtIndex(trust,i);
            if (cert) [certificates addObject:(id)cert];
        }
        list=certificates;
    }
    for (id cert in list) {
        NSData *data=[(id)SecCertificateCopyData((SecCertificateRef)cert) autorelease];
        if (!data.length || data.length>UINT32_MAX) continue;
        NSString *subject=[(id)SecCertificateCopySubjectSummary((SecCertificateRef)cert) autorelease];
        uint8_t hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256(data.bytes,(CC_LONG)data.length,hash);
        NSMutableString *fingerprint=[NSMutableString string];
        for (size_t i=0;i<sizeof(hash);i++) [fingerprint appendFormat:i?@":%02X":@"%02X",hash[i]];
        [sections addObject:[NSString stringWithFormat:@"%@\nSHA-256  %@",subject ?: @"X.509 certificate",fingerprint]];
        if (!group) break;
    }
    if (!sections.count) [sections addObject:@"No certificates were supplied."];
    panel.informativeText=[sections componentsJoinedByString:@"\n\n"];
    [panel addButtonWithTitle:_defaultButtonTitle ?: @"OK"];
    if (_alternateButtonTitle.length) [panel addButtonWithTitle:_alternateButtonTitle];
    return panel;
}
- (SecTrustRef)trustForList:(NSArray *)list {
    SecTrustRef trust=NULL;
    if (_policies.count && list.count) SecTrustCreateWithCertificates((CFTypeRef)list,(CFTypeRef)_policies,&trust);
    return trust;
}
- (NSInteger)runModalForCertificates:(NSArray *)list showGroup:(BOOL)group {
    SecTrustRef trust=[self trustForList:list];NSAlert *alert=[self alertForTrust:trust certificates:list group:group];
    if (trust) CFRelease(trust);
    return alert.runModal==NSAlertFirstButtonReturn ? NSModalResponseOK : NSModalResponseCancel;
}
- (NSInteger)runModalForTrust:(SecTrustRef)trust showGroup:(BOOL)group {
    return [self alertForTrust:trust certificates:nil group:group].runModal==NSAlertFirstButtonReturn ? NSModalResponseOK : NSModalResponseCancel;
}
- (void)show:(NSAlert *)alert window:(NSWindow *)window target:(id)delegate selector:(SEL)selector context:(void *)context {
    [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        if (delegate && selector && [delegate respondsToSelector:selector])
            ((void(*)(id,SEL,id,NSInteger,void *))[delegate methodForSelector:selector])(delegate,selector,self,
                response==NSAlertFirstButtonReturn ? NSModalResponseOK : NSModalResponseCancel,context);
    }];
}
- (void)beginSheetForWindow:(NSWindow *)window modalDelegate:(id)d didEndSelector:(SEL)s contextInfo:(void *)context certificates:(NSArray *)list showGroup:(BOOL)group {
    SecTrustRef trust=[self trustForList:list];NSAlert *alert=[self alertForTrust:trust certificates:list group:group];
    if(trust) CFRelease(trust);[self show:alert window:window target:d selector:s context:context];
}
- (void)beginSheetForWindow:(NSWindow *)window modalDelegate:(id)d didEndSelector:(SEL)s contextInfo:(void *)context trust:(SecTrustRef)trust showGroup:(BOOL)group {
    [self show:[self alertForTrust:trust certificates:nil group:group] window:window target:d selector:s context:context];
}
@end
