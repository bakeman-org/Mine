/* SPDX-License-Identifier: MIT -- ModelIO public interface with real Wavefront OBJ mesh parsing/export. */
#pragma once
#import <Foundation/Foundation.h>

@interface MDLObject : NSObject
@property(nonatomic, copy) NSString *name;
@property(nonatomic, assign) MDLObject *parent;
@property(nonatomic, readonly) NSArray<MDLObject *> *children;
- (void)addChild:(MDLObject *)child;
@end

@interface MDLVertexDescriptor : NSObject <NSCopying>
@property(nonatomic, retain) NSMutableArray *attributes;
@property(nonatomic, retain) NSMutableArray *layouts;
- (void)reset;
@end

@interface MDLMesh : MDLObject
@property(nonatomic, readonly) NSUInteger vertexCount;
@property(nonatomic, readonly) NSUInteger faceCount;
@property(nonatomic, readonly) NSData *vertexPositionsData;
@property(nonatomic, readonly) NSData *faceIndicesData;
@property(nonatomic, copy) MDLVertexDescriptor *vertexDescriptor;
- (instancetype)initWithName:(NSString *)name positions:(NSData *)positions indices:(NSData *)indices;
@end

@interface MDLAsset : NSObject
@property(nonatomic, readonly) NSURL *URL;
@property(nonatomic, readonly) NSUInteger count;
+ (BOOL)canImportFileExtension:(NSString *)extension;
+ (BOOL)canExportFileExtension:(NSString *)extension;
- (instancetype)initWithURL:(NSURL *)URL;
- (void)addObject:(MDLObject *)object;
- (void)removeObject:(MDLObject *)object;
- (MDLObject *)objectAtIndex:(NSUInteger)index;
- (BOOL)exportAssetToURL:(NSURL *)URL error:(NSError **)error;
@end
