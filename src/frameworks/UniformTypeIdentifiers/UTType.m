/* SPDX-License-Identifier: MIT -- real UTType objects over shared CoreServices UTI registry. */
#define MINE_UTTYPE_DEFINE_GLOBALS 1
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <CoreServices/UTType.h>
NSString *const UTTagClassFilenameExtension=@"public.filename-extension",*const UTTagClassMIMEType=@"public.mime-type",*const UTTagClassOSType=@"com.apple.ostype";
UTType *UTTypeItem;
UTType *UTTypeContent;
UTType *UTTypeUTF8PlainText;
UTType *UTTypeInternetLocation;
UTType *UTTypeInternetShortcut;
UTType *UTTypeData;
UTType *UTTypePackage;
UTType *UTTypeImage;
UTType *UTTypeJPEG;
UTType *UTTypePNG;
UTType *UTTypeTIFF;
UTType *UTTypeGIF;
UTType *UTTypeBMP;
UTType *UTTypeICO;
UTType *UTTypeICNS;
UTType *UTTypeSVG;
UTType *UTTypeHEIC;
UTType *UTTypeLivePhoto;
UTType *UTTypeMovie;
UTType *UTTypeVideo;
UTType *UTTypeAudio;
UTType *UTTypeQuickTimeMovie;
UTType *UTTypeMPEG;
UTType *UTTypeMPEG2Video;
UTType *UTTypeMPEG4Movie;
UTType *UTTypeAVI;
UTType *UTTypeMP3;
UTType *UTTypeMPEG4Audio;
UTType *UTTypeAIFF;
UTType *UTTypeWAV;
UTType *UTTypePDF;
UTType *UTType3DContent;
UTType *UTTypeBundle;
UTType *UTTypeExecutable;
UTType *UTTypeDirectory;
UTType *UTTypeApplication;
UTType *UTTypeApplicationBundle;
UTType *UTTypeFileURL;
UTType *UTTypeVCard;
extern Boolean MineUTTypeRegisterExportedIdentifier(CFStringRef, CFStringRef);
@implementation UTType
+ (instancetype)mineTypeWithExportedIdentifier:(NSString *)identifier conformingToType:(UTType *)parent {
    if (!MineUTTypeRegisterExportedIdentifier((CFStringRef)identifier, (CFStringRef)parent.identifier)) return nil;
    return [self typeWithIdentifier:identifier];
}
+ (instancetype)typeWithIdentifier:(NSString *)ident { if(!ident)[[NSException exceptionWithName:NSInternalInconsistencyException reason:@"Invalid parameter not satisfying: identifier != nil" userInfo:nil] raise];NSDictionary *d=(id)UTTypeCopyDeclaration((CFStringRef)ident);if(!d)return nil;UTType *t=[[[self alloc]init]autorelease];t->_identifier=[d[@"UTTypeIdentifier"] copy];[d release];return t; }
+ (NSArray *)typesWithTag:(NSString *)tag tagClass:(NSString *)tagClass conformingToType:(UTType *)parent { NSArray *ids=(id)UTTypeCreateAllIdentifiersForTag((CFStringRef)tagClass,(CFStringRef)tag,(CFStringRef)parent.identifier);NSMutableArray *result=[NSMutableArray array];for(NSString *i in ids){UTType *t=[self typeWithIdentifier:i];if(t)[result addObject:t];}[ids release];return result; }
+ (instancetype)typeWithTag:(NSString *)tag tagClass:(NSString *)tagClass conformingToType:(UTType *)p { return [[self typesWithTag:tag tagClass:tagClass conformingToType:p] firstObject]; }
+ (instancetype)typeWithFilenameExtension:(NSString *)ext { return [self typeWithFilenameExtension:ext conformingToType:nil]; }
+ (instancetype)typeWithFilenameExtension:(NSString *)ext conformingToType:(UTType *)p { return [self typeWithTag:ext tagClass:UTTagClassFilenameExtension conformingToType:p]; }
+ (instancetype)typeWithMIMEType:(NSString *)mime { return [self typeWithMIMEType:mime conformingToType:nil]; }
+ (instancetype)typeWithMIMEType:(NSString *)mime conformingToType:(UTType *)p { return [self typeWithTag:mime tagClass:UTTagClassMIMEType conformingToType:p]; }
- (void)dealloc { [_identifier release];[super dealloc]; }
- (NSString *)identifier { return _identifier; }
- (id)copyWithZone:(NSZone *)zone { (void)zone;return [self retain]; }
- (BOOL)isEqual:(id)other { return [other isKindOfClass:UTType.class]&&UTTypeEqual((CFStringRef)_identifier,(CFStringRef)[other identifier]); }
- (NSUInteger)hash { return _identifier.hash; }
- (NSString *)description { return _identifier; }
- (NSString *)preferredFilenameExtension { return [(id)UTTypeCopyPreferredTagWithClass((CFStringRef)_identifier,kUTTagClassFilenameExtension) autorelease]; }
- (NSString *)preferredMIMEType { return [(id)UTTypeCopyPreferredTagWithClass((CFStringRef)_identifier,kUTTagClassMIMEType) autorelease]; }
- (NSString *)localizedDescription { return [(id)UTTypeCopyDescription((CFStringRef)_identifier) autorelease]; }
- (NSDictionary *)tags { NSDictionary *d=(id)UTTypeCopyDeclaration((CFStringRef)_identifier);id result=[[d[@"UTTypeTagSpecification"] retain] autorelease];[d release];return result; }
- (BOOL)isDeclared { return UTTypeIsDeclared((CFStringRef)_identifier); }
- (BOOL)isDynamic { return UTTypeIsDynamic((CFStringRef)_identifier); }
- (BOOL)isPublicType { return [_identifier hasPrefix:@"public."]; }
- (NSSet *)supertypes { NSMutableSet *seen=[NSMutableSet setWithObject:_identifier],*result=[NSMutableSet set];NSMutableArray *pending=[NSMutableArray arrayWithObject:_identifier];while(pending.count){NSString *ident=[[pending lastObject] retain];[pending removeLastObject];NSDictionary *d=(id)UTTypeCopyDeclaration((CFStringRef)ident);for(NSString *i in d[@"UTTypeConformsTo"]){if([seen containsObject:i])continue;[seen addObject:i];[pending addObject:i];UTType *t=[UTType typeWithIdentifier:i];if(t)[result addObject:t];}[d release];[ident release];}return [NSSet setWithSet:result]; }
- (BOOL)conformsToType:(UTType *)t { return t&&UTTypeConformsTo((CFStringRef)_identifier,(CFStringRef)t.identifier); }
- (BOOL)isSubtypeOfType:(UTType *)t { return ![self isEqual:t]&&[self conformsToType:t]; }
- (BOOL)isSupertypeOfType:(UTType *)t { return [t isSubtypeOfType:self]; }
@end
__attribute__((constructor))static void constants(void) { @autoreleasepool {
    UTTypeItem=[[UTType typeWithIdentifier:@"public.item"] retain];
    UTTypeContent=[[UTType typeWithIdentifier:@"public.content"] retain];
    UTTypeUTF8PlainText=[[UTType typeWithIdentifier:@"public.utf8-plain-text"] retain];
    UTTypeInternetLocation=[[UTType typeWithIdentifier:@"com.apple.internet-location"] retain];
    UTTypeInternetShortcut=[[UTType typeWithIdentifier:@"com.apple.internet-shortcut"] retain];
    UTTypeData=[[UTType typeWithIdentifier:@"public.data"] retain];
    UTTypePackage=[[UTType typeWithIdentifier:@"com.apple.package"] retain];
    UTTypeImage=[[UTType typeWithIdentifier:@"public.image"] retain];
    UTTypeJPEG=[[UTType typeWithIdentifier:@"public.jpeg"] retain];
    UTTypePNG=[[UTType typeWithIdentifier:@"public.png"] retain];
    UTTypeTIFF=[[UTType typeWithIdentifier:@"public.tiff"] retain];
    UTTypeGIF=[[UTType typeWithIdentifier:@"com.compuserve.gif"] retain];
    UTTypeBMP=[[UTType typeWithIdentifier:@"com.microsoft.bmp"] retain];
    UTTypeICO=[[UTType typeWithIdentifier:@"com.microsoft.ico"] retain];
    UTTypeICNS=[[UTType typeWithIdentifier:@"com.apple.icns"] retain];
    UTTypeSVG=[[UTType typeWithIdentifier:@"public.svg-image"] retain];
    UTTypeHEIC=[[UTType typeWithIdentifier:@"public.heic"] retain];
    UTTypeLivePhoto=[[UTType typeWithIdentifier:@"com.apple.live-photo"] retain];
    UTTypeMovie=[[UTType typeWithIdentifier:@"public.movie"] retain];
    UTTypeVideo=[[UTType typeWithIdentifier:@"public.video"] retain];
    UTTypeAudio=[[UTType typeWithIdentifier:@"public.audio"] retain];
    UTTypeQuickTimeMovie=[[UTType typeWithIdentifier:@"com.apple.quicktime-movie"] retain];
    UTTypeMPEG=[[UTType typeWithIdentifier:@"public.mpeg"] retain];
    UTTypeMPEG2Video=[[UTType typeWithIdentifier:@"public.mpeg-2-video"] retain];
    UTTypeMPEG4Movie=[[UTType typeWithIdentifier:@"public.mpeg-4"] retain];
    UTTypeAVI=[[UTType typeWithIdentifier:@"public.avi"] retain];
    UTTypeMP3=[[UTType typeWithIdentifier:@"public.mp3"] retain];
    UTTypeMPEG4Audio=[[UTType typeWithIdentifier:@"public.mpeg-4-audio"] retain];
    UTTypeAIFF=[[UTType typeWithIdentifier:@"public.aiff-audio"] retain];
    UTTypeWAV=[[UTType typeWithIdentifier:@"com.microsoft.waveform-audio"] retain];
    UTTypePDF=[[UTType typeWithIdentifier:@"com.adobe.pdf"] retain];
    UTType3DContent=[[UTType typeWithIdentifier:@"public.3d-content"] retain];
    UTTypeBundle=[[UTType typeWithIdentifier:@"com.apple.bundle"] retain];
    UTTypeExecutable=[[UTType typeWithIdentifier:@"com.apple.executable"] retain];
    UTTypeDirectory=[[UTType typeWithIdentifier:@"public.directory"] retain];
    UTTypeApplication=[[UTType typeWithIdentifier:@"com.apple.application-bundle"] retain];
    UTTypeApplicationBundle=UTTypeApplication;
    UTTypeFileURL=[[UTType typeWithIdentifier:@"public.file-url"] retain];
    UTTypeVCard=[[UTType typeWithIdentifier:@"public.vcard"] retain];
} }
