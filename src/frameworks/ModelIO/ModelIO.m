/* SPDX-License-Identifier: MIT -- ModelIO Wavefront .obj parser & serializer implementation. */
#import <ModelIO/ModelIO.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

@implementation MDLObject { NSString *_name; MDLObject *_parent; NSMutableArray<MDLObject *> *_children; }
@synthesize name = _name, parent = _parent;
- (instancetype)init {
    if ((self = [super init])) { _name = [@"" copy]; _children = [NSMutableArray new]; }
    return self;
}
- (NSArray<MDLObject *> *)children { return [[_children copy] autorelease]; }
- (void)addChild:(MDLObject *)child {
    if (!child) return;
    child->_parent = self;
    [_children addObject:child];
}
- (void)dealloc { [_name release]; [_children release]; [super dealloc]; }
@end

@implementation MDLVertexDescriptor { NSMutableArray *_attributes, *_layouts; }
@synthesize attributes = _attributes, layouts = _layouts;
- (instancetype)init {
    if ((self = [super init])) { _attributes = [NSMutableArray new]; _layouts = [NSMutableArray new]; }
    return self;
}
- (void)reset { [_attributes removeAllObjects]; [_layouts removeAllObjects]; }
- (id)copyWithZone:(NSZone *)zone {
    MDLVertexDescriptor *c = [[[self class] allocWithZone:zone] init];
    c.attributes = [[_attributes mutableCopy] autorelease];
    c.layouts = [[_layouts mutableCopy] autorelease];
    return c;
}
- (void)dealloc { [_attributes release]; [_layouts release]; [super dealloc]; }
@end

@implementation MDLMesh {
    NSData *_vertexPositionsData, *_faceIndicesData;
    MDLVertexDescriptor *_vertexDescriptor;
}
@synthesize vertexPositionsData = _vertexPositionsData, faceIndicesData = _faceIndicesData,
            vertexDescriptor = _vertexDescriptor;
- (instancetype)initWithName:(NSString *)name positions:(NSData *)positions indices:(NSData *)indices {
    if ((self = [super init])) {
        self.name = name ?: @"Mesh";
        _vertexPositionsData = [positions copy] ?: [[NSData alloc] init];
        _faceIndicesData = [indices copy] ?: [[NSData alloc] init];
    }
    return self;
}
- (NSUInteger)vertexCount { return _vertexPositionsData.length / (sizeof(float) * 3); }
- (NSUInteger)faceCount { return _faceIndicesData.length / (sizeof(uint32_t) * 3); }
- (void)dealloc {
    [_vertexPositionsData release]; [_faceIndicesData release]; [_vertexDescriptor release];
    [super dealloc];
}
@end

@implementation MDLAsset { NSURL *_URL; NSMutableArray<MDLObject *> *_objects; }
@synthesize URL = _URL;
+ (BOOL)canImportFileExtension:(NSString *)extension {
    return [[extension lowercaseString] isEqualToString:@"obj"];
}
+ (BOOL)canExportFileExtension:(NSString *)extension {
    return [[extension lowercaseString] isEqualToString:@"obj"];
}
- (instancetype)init {
    if ((self = [super init])) _objects = [NSMutableArray new];
    return self;
}
- (void)mineParseOBJ:(NSString *)text {
    NSMutableData *positions = [NSMutableData data];
    NSMutableData *indices = [NSMutableData data];
    NSString *currentName = @"Mesh";
    NSArray<NSString *> *lines = [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    for (NSString *rawLine in lines) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (!line.length || [line hasPrefix:@"#"]) continue;
        if ([line hasPrefix:@"o "] || [line hasPrefix:@"g "]) {
            NSString *nextName = [[line substringFromIndex:2] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (nextName.length) currentName = nextName;
        } else if ([line hasPrefix:@"v "]) {
            float xyz[3] = {0, 0, 0};
            if (sscanf(line.UTF8String + 2, "%f %f %f", &xyz[0], &xyz[1], &xyz[2]) == 3)
                [positions appendBytes:xyz length:sizeof(xyz)];
        } else if ([line hasPrefix:@"f "]) {
            NSArray<NSString *> *parts = [[line substringFromIndex:2] componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            uint32_t poly[64];
            NSUInteger count = 0;
            NSUInteger vtotal = positions.length / (sizeof(float) * 3);
            for (NSString *tok in parts) {
                if (!tok.length || count >= 64) continue;
                long idx = strtol(tok.UTF8String, NULL, 10);
                if (idx > 0) idx -= 1;
                else if (idx < 0) idx = (long)vtotal + idx;
                if (idx >= 0 && (NSUInteger)idx < vtotal) poly[count++] = (uint32_t)idx;
            }
            for (NSUInteger i = 1; i + 1 < count; ++i) {
                uint32_t tri[3] = {poly[0], poly[i], poly[i + 1]};
                [indices appendBytes:tri length:sizeof(tri)];
            }
        }
    }
    if (positions.length > 0) {
        MDLMesh *mesh = [[MDLMesh alloc] initWithName:currentName positions:positions indices:indices];
        [_objects addObject:mesh];
        [mesh release];
    }
}
- (instancetype)initWithURL:(NSURL *)URL {
    if ((self = [self init])) {
        _URL = [URL copy];
        if (URL.isFileURL) {
            NSString *text = [NSString stringWithContentsOfURL:URL encoding:NSUTF8StringEncoding error:NULL];
            if (text) [self mineParseOBJ:text];
        }
    }
    return self;
}
- (NSUInteger)count { return _objects.count; }
- (void)addObject:(MDLObject *)object { if (object) [_objects addObject:object]; }
- (void)removeObject:(MDLObject *)object { if (object) [_objects removeObject:object]; }
- (MDLObject *)objectAtIndex:(NSUInteger)index { return index < _objects.count ? _objects[index] : nil; }
- (BOOL)exportAssetToURL:(NSURL *)URL error:(NSError **)error {
    if (error) *error = nil;
    if (!URL || !URL.isFileURL) return NO;
    NSMutableString *out = [NSMutableString stringWithString:@"# Mine ModelIO OBJ export\n"];
    uint32_t vertexBase = 1;
    for (MDLObject *obj in _objects) {
        if (![obj isKindOfClass:MDLMesh.class]) continue;
        MDLMesh *mesh = (MDLMesh *)obj;
        [out appendFormat:@"o %@\n", mesh.name.length ? mesh.name : @"Mesh"];
        const float *verts = (const float *)mesh.vertexPositionsData.bytes;
        NSUInteger vcount = mesh.vertexCount;
        for (NSUInteger i = 0; i < vcount; ++i)
            [out appendFormat:@"v %.6f %.6f %.6f\n", verts[i * 3], verts[i * 3 + 1], verts[i * 3 + 2]];
        const uint32_t *idx = (const uint32_t *)mesh.faceIndicesData.bytes;
        NSUInteger fcount = mesh.faceCount;
        for (NSUInteger i = 0; i < fcount; ++i)
            [out appendFormat:@"f %u %u %u\n", idx[i * 3] + vertexBase, idx[i * 3 + 1] + vertexBase, idx[i * 3 + 2] + vertexBase];
        vertexBase += (uint32_t)vcount;
    }
    return [out writeToURL:URL atomically:YES encoding:NSUTF8StringEncoding error:error];
}
- (void)dealloc { [_URL release]; [_objects release]; [super dealloc]; }
@end
