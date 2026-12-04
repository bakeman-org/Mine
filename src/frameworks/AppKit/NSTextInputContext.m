/* SPDX-License-Identifier: MIT -- own direct committed-text and command dispatch.
 * No host IME/candidate protocol is advertised by this slice. */
#import <AppKit/AppKit.h>
#import <AppKit/NSTextInputContext.h>
#import <objc/runtime.h>
@interface NSObject (MineLegacyTextInput)
- (void)insertText:(id)text;
@end
@interface MineInputContextWeakBox : NSObject {@public __weak NSTextInputContext *value;}
@end
@implementation MineInputContextWeakBox
@end
static NSString *const currentContextKey=@"Mine.AppKit.currentTextInputContext";
static char responderContextKey;
@implementation NSTextInputContext {
    __weak id<NSTextInputClient> _client;
    NSRect _characterRect;
    BOOL _coordinatesValid,_discarding;
    BOOL _acceptsGlyphInfo;
    NSArray *_allowedInputSourceLocales;
}
- (instancetype)initWithClient:(id<NSTextInputClient>)client {
    if(!client){[self release];return nil;}
    if((self=[super init]))_client=client;
    return self;
}
- (id<NSTextInputClient>)client{return _client;}
- (BOOL)acceptsGlyphInfo{return _acceptsGlyphInfo;}
- (void)setAcceptsGlyphInfo:(BOOL)value{_acceptsGlyphInfo=!!value;}
- (NSArray*)allowedInputSourceLocales{return _allowedInputSourceLocales;}
- (void)setAllowedInputSourceLocales:(NSArray*)locales {
    NSArray *copy=[locales copy];[_allowedInputSourceLocales release];_allowedInputSourceLocales=copy;
}
- (id)selectedKeyboardInputSource{return nil;}
- (void)dealloc{[self deactivate];[_allowedInputSourceLocales release];[super dealloc];}
+ (NSTextInputContext*)currentInputContext {
    MineInputContextWeakBox *box=[NSThread currentThread].threadDictionary[currentContextKey];
    return box?box->value:nil;
}
- (void)activate {
    NSMutableDictionary *dictionary=[NSThread currentThread].threadDictionary;
    MineInputContextWeakBox *box=dictionary[currentContextKey];
    if(!box){box=[[[MineInputContextWeakBox alloc]init]autorelease];dictionary[currentContextKey]=box;}
    box->value=self;
}
- (void)deactivate {
    NSMutableDictionary *dictionary=[NSThread currentThread].threadDictionary;
    MineInputContextWeakBox *box=dictionary[currentContextKey];
    if(box&&box->value==self)[dictionary removeObjectForKey:currentContextKey];
}
- (void)discardMarkedText {
    id<NSTextInputClient> client=_client;
    if(_discarding||![client respondsToSelector:@selector(unmarkText)])return;
    if([client respondsToSelector:@selector(hasMarkedText)]&&![client hasMarkedText])return;
    _discarding=YES;@try{[client unmarkText];}@finally{_discarding=NO;_coordinatesValid=NO;}
}
- (void)invalidateCharacterCoordinates {
    _coordinatesValid=NO;
    id<NSTextInputClient> client=_client;
    if([client respondsToSelector:@selector(firstRectForCharacterRange:actualRange:)]) {
        NSRange range=[client respondsToSelector:@selector(selectedRange)]?[client selectedRange]:NSMakeRange(NSNotFound,0);
        _characterRect=[client firstRectForCharacterRange:range actualRange:NULL];_coordinatesValid=YES;
    }
}
- (BOOL)handleEvent:(NSEvent*)event {
    id<NSTextInputClient> client=_client;
    if(!client||![event isKindOfClass:NSEvent.class]||event.type!=NSEventTypeKeyDown)return NO;
    NSString *text=event.characters;
    SEL command=NULL;
    if(event.modifierFlags&NSEventModifierFlagCommand) {
        // Menu equivalents have already had their normal target/action pass.
        // Tell the client this remaining key is a non-text command so custom
        // clients can dispatch the original shortcut themselves.
        command=@selector(noop:);
    } else if(event.modifierFlags&NSEventModifierFlagControl)return NO;
    // Reuse the existing direct-keyboard contract: physical command keys work
    // even if the compositor supplied no printable text for that key.
    if(!command)switch(event.keyCode){
        case 36:case 76:command=@selector(insertNewline:);break;
        case 48:command=(event.modifierFlags&NSEventModifierFlagShift)?@selector(insertBacktab:):@selector(insertTab:);break;
        case 51:command=@selector(deleteBackward:);break;
        case 117:command=@selector(deleteForward:);break;
        case 53:command=@selector(cancelOperation:);break;
        case 123:command=(event.modifierFlags&NSEventModifierFlagShift)?@selector(moveLeftAndModifySelection:):@selector(moveLeft:);break;
        case 124:command=(event.modifierFlags&NSEventModifierFlagShift)?@selector(moveRightAndModifySelection:):@selector(moveRight:);break;
        case 125:command=(event.modifierFlags&NSEventModifierFlagShift)?@selector(moveDownAndModifySelection:):@selector(moveDown:);break;
        case 126:command=(event.modifierFlags&NSEventModifierFlagShift)?@selector(moveUpAndModifySelection:):@selector(moveUp:);break;
        case 115:command=@selector(moveToBeginningOfDocument:);break;
        case 119:command=@selector(moveToEndOfDocument:);break;
    }
    unichar first=text.length?[text characterAtIndex:0]:0;
    if(!command&&text.length==1)switch(first){
        case 0x7f:case 0x08:command=@selector(deleteBackward:);break;
        case 0x0d:case 0x0a:command=@selector(insertNewline:);break;
        case 0x09:command=(event.modifierFlags&NSEventModifierFlagShift)?@selector(insertBacktab:):@selector(insertTab:);break;
        case 0x1b:command=@selector(cancelOperation:);break;
        case 0xf700:command=@selector(moveUp:);break;
        case 0xf701:command=@selector(moveDown:);break;
        case 0xf702:command=@selector(moveLeft:);break;
        case 0xf703:command=@selector(moveRight:);break;
        case 0xf728:command=@selector(deleteForward:);break;
        case 0xf729:command=@selector(moveToBeginningOfDocument:);break;
        case 0xf72b:command=@selector(moveToEndOfDocument:);break;
    }
    if(command){
        if(![client respondsToSelector:@selector(doCommandBySelector:)])return NO;
        [client doCommandBySelector:command];_coordinatesValid=NO;return YES;
    }
    if(!text.length)return NO;
    for(NSUInteger i=0;i<text.length;++i){unichar ch=[text characterAtIndex:i];if(ch<0x20||ch==0x7f||(ch>=0xf700&&ch<=0xf8ff))return NO;}
    if([client respondsToSelector:@selector(insertText:replacementRange:)])
        [client insertText:text replacementRange:NSMakeRange(NSNotFound,0)];
    else if([client respondsToSelector:@selector(insertText:)])
        [(id)client insertText:text];
    else return NO;
    _coordinatesValid=NO;return YES;
}
@end
@implementation NSResponder (MineTextInputContext)
- (NSTextInputContext*)inputContext {
    if(![self respondsToSelector:@selector(insertText:replacementRange:)]&&
       ![self respondsToSelector:@selector(insertText:)])return nil;
    @synchronized(self){
        NSTextInputContext *context=objc_getAssociatedObject(self,&responderContextKey);
        if(!context){context=[[[NSTextInputContext alloc]initWithClient:(id)self]autorelease];objc_setAssociatedObject(self,&responderContextKey,context,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
        return context;
    }
}
@end
