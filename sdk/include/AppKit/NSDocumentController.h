/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSURL.h>
@class NSCoder, NSDocument, NSWindow;
@interface NSDocumentController : NSObject
+ (NSDocumentController *)sharedDocumentController;
- (instancetype)initWithCoder:(NSCoder *)coder;
@property(readonly, copy) NSArray<NSDocument *> *documents;
@property(readonly, retain) NSDocument *currentDocument;
@property(readonly) BOOL hasEditedDocuments;
- (void)addDocument:(NSDocument *)document;
- (void)removeDocument:(NSDocument *)document;
- (NSDocument *)documentForWindow:(NSWindow *)window;
- (NSDocument *)documentForURL:(NSURL *)url;
- (nullable Class)documentClassForType:(NSString *)typeName;
@property(readonly, copy, nullable) NSString *defaultType;
- (nullable NSString *)typeForContentsOfURL:(NSURL *)url error:(NSError **)error;
- (nullable NSDocument *)makeDocumentForURL:(nullable NSURL *)url
                       withContentsOfURL:(NSURL *)contentsURL ofType:(NSString *)type error:(NSError **)error;
- (nullable NSDocument *)makeDocumentWithContentsOfURL:(NSURL *)url ofType:(NSString *)type error:(NSError **)error;
- (nullable NSDocument *)openDocumentWithContentsOfURL:(NSURL *)url display:(BOOL)display error:(NSError **)error;
- (BOOL)reopenDocumentForURL:(nullable NSURL *)url withContentsOfURL:(NSURL *)contentsURL error:(NSError **)error;
@property(readonly) NSUInteger maximumRecentDocumentCount;
@property(readonly, copy) NSArray<NSURL *> *recentDocumentURLs;
- (void)noteNewRecentDocumentURL:(NSURL *)url;
- (void)clearRecentDocuments:(id)sender;
@end
