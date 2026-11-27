/* SPDX-License-Identifier: MIT */
#import <CoreMediaIO/CoreMediaIO.h>
#import <CoreFoundation/CFRuntime.h>
#import <Foundation/Foundation.h>
#import <AudioUnit/AudioUnit.h>
#include <pthread.h>
#include <string.h>

enum {
    graphBadNode = -67520,
    graphWrongState = -67517,
    graphUnknownProperty = -67456,
    graphReadOnly = -67444,
    graphBadSize = -67443,
    graphEndOfData = 1,
    graphRunning = 3,
    graphAllowsFormatChanges = 9,
    graphOptions = 10,
};

typedef enum { GraphIdle, GraphInitialized, GraphRunning, GraphPaused } GraphState;
typedef struct {
    CMIOGraphNode node;
    UInt32 scope, property, element, qualifier;
} GraphAddress;

@interface MineCMIOGraphNode : NSObject {
@public
    CMIOGraphNode identifier;
    UInt32 designation, index;
    ComponentDescription description;
    ComponentInstance legacyUnit;
    AudioUnit audioUnit;
    BOOL ownsLegacyUnit;
}
@end
@implementation MineCMIOGraphNode
- (void)dealloc {
    if (audioUnit) AudioComponentInstanceDispose(audioUnit);
    if (legacyUnit && ownsLegacyUnit) CloseComponent(legacyUnit);
    [super dealloc];
}
@end

@interface MineCMIOGraphListener : NSObject {
@public
    GraphAddress address;
    CMIOGraphPropertyListenerProc callback;
    void *context;
}
@end
@implementation MineCMIOGraphListener
@end

@interface MineCMIOGraph : NSObject {
@public
    NSMutableDictionary<NSNumber *, MineCMIOGraphNode *> *nodes;
    NSMutableData *connections;
    NSMutableArray<MineCMIOGraphListener *> *listeners;
    NSArray<MineCMIOGraphNode *> *outputs;
    CFDictionaryRef options;
    CMIOGraphNode nextIdentifier;
    GraphState state;
    BOOL changing;
    Boolean endOfData, allowsFormatChanges;
}
@end
@implementation MineCMIOGraph
- (instancetype)init {
    if (!(self = [super init])) return nil;
    nodes = [NSMutableDictionary new];
    connections = [NSMutableData new];
    listeners = [NSMutableArray new];
    nextIdentifier = 1;
    return self;
}
- (void)dealloc {
    for (MineCMIOGraphNode *node in outputs) AudioOutputUnitStop(node->audioUnit);
    [outputs release];
    [listeners release];
    [connections release];
    [nodes release];
    if (options) CFRelease(options);
    [super dealloc];
}
@end

struct OpaqueCMIOGraph {
    CFRuntimeBase base;
    MineCMIOGraph *implementation;
};

static CFTypeID graphType;
static pthread_once_t registerOnce = PTHREAD_ONCE_INIT;
static void finalizeGraph(CFTypeRef value) {
    [((CMIOGraphRef)value)->implementation release];
}
static void registerGraphType(void) {
    const CFRuntimeClass descriptor = {.className = "CMIOGraph", .finalize = finalizeGraph};
    graphType = _CFRuntimeRegisterClass(&descriptor);
}
static MineCMIOGraph *implementation(CMIOGraphRef graph) {
    pthread_once(&registerOnce, registerGraphType);
    return graph && graphType && CFGetTypeID(graph) == graphType ? graph->implementation : nil;
}

OSStatus CMIOGraphCreate(CFAllocatorRef allocator, CMIOGraphRef *result) {
    if (!result) return -50;
    *result = NULL;
    pthread_once(&registerOnce, registerGraphType);
    if (!graphType) return -108;
    CMIOGraphRef graph = (CMIOGraphRef)_CFRuntimeCreateInstance(allocator, graphType,
        sizeof(*graph) - sizeof(graph->base), NULL);
    if (!graph) return -108;
    graph->implementation = [MineCMIOGraph new];
    if (!graph->implementation) { CFRelease(graph); return -108; }
    *result = graph;
    return 0;
}

void CMIOGraphRelease(CMIOGraphRef graph) {
    if (implementation(graph)) CFRelease(graph);
}

static MineCMIOGraphNode *nodeByDesignation(MineCMIOGraph *graph, UInt32 designation, UInt32 index) {
    for (NSNumber *key in graph->nodes) {
        MineCMIOGraphNode *node = graph->nodes[key];
        if (node->designation == designation && node->index == index) return node;
    }
    return nil;
}

static OSStatus openGraphNode(MineCMIOGraphNode *node, ComponentInstance instance,
    const ComponentDescription *description, CFDictionaryRef config) {
    if (instance) {
        OSStatus status = GetComponentInfo((Component)instance, &node->description, NULL, NULL, NULL);
        if (!status) node->legacyUnit = instance;
        return status;
    }
    if (description) node->description = *description;
    else {
        if (!config || CFGetTypeID(config) != CFDictionaryGetTypeID()) return -50;
        NSDictionary *settings = (NSDictionary *)config;
        NSNumber *type = settings[@"type"], *subtype = settings[@"subtype"], *manufacturer = settings[@"manufacturer"];
        if (![type isKindOfClass:NSNumber.class] || ![subtype isKindOfClass:NSNumber.class] ||
            ![manufacturer isKindOfClass:NSNumber.class]) return -50;
        node->description = (ComponentDescription){type.unsignedIntValue, subtype.unsignedIntValue,
                                                  manufacturer.unsignedIntValue, 0, 0};
    }
    ComponentDescription d = node->description;
    if (!d.componentType || !d.componentSubType || !d.componentManufacturer) return -50;
    AudioComponentDescription audio = {d.componentType, d.componentSubType, d.componentManufacturer,
                                        d.componentFlags, d.componentFlagsMask};
    AudioComponent component = AudioComponentFindNext(NULL, &audio);
    if (component) return AudioComponentInstanceNew(component, &node->audioUnit);
    Component legacy = FindNextComponent(NULL, &d);
    if (!legacy) return kCMIOHardwareUnsupportedOperationError;
    OSStatus status = OpenAComponent(legacy, &node->legacyUnit);
    node->ownsLegacyUnit = status == 0;
    return status;
}

OSStatus CMIOGraphCreateNode(CMIOGraphRef ref, UInt32 designation, UInt32 index, ComponentInstance instance,
    const ComponentDescription *description, CFDictionaryRef config, CMIOGraphNode *result) {
    if (!result) return -50;
    *result = 0;
    MineCMIOGraph *graph = implementation(ref);
    if (!graph) return -50;
    @autoreleasepool {
        @synchronized(graph) {
            if (graph->state != GraphIdle || graph->changing) return graphWrongState;
            if (!graph->nextIdentifier || nodeByDesignation(graph, designation, index)) return -50;
        }
        MineCMIOGraphNode *node = [[MineCMIOGraphNode new] autorelease];
        OSStatus status = openGraphNode(node, instance, description, config);
        if (status) return status;
        @synchronized(graph) {
            if (graph->state != GraphIdle || graph->changing) return graphWrongState;
            if (!graph->nextIdentifier || nodeByDesignation(graph, designation, index)) return -50;
            node->identifier = graph->nextIdentifier++;
            node->designation = designation;
            node->index = index;
            graph->nodes[@(node->identifier)] = node;
            *result = node->identifier;
        }
    }
    return 0;
}

OSStatus CMIOGraphGetNodeByFunctionalDesignationAndIndex(CMIOGraphRef ref, UInt32 designation, UInt32 index,
    CMIOGraphNode *result) {
    MineCMIOGraph *graph = implementation(ref);
    if (!graph || !result) return -50;
    *result = 0;
    @synchronized(graph) {
        MineCMIOGraphNode *node = nodeByDesignation(graph, designation, index);
        if (!node) return graphBadNode;
        *result = node->identifier;
    }
    return 0;
}

OSStatus CMIOGraphGetNodeInfo(CMIOGraphRef ref, CMIOGraphNode identifier, UInt32 *designation, UInt32 *index,
    ComponentDescription *description, ComponentInstance *instance, void **unit) {
    MineCMIOGraph *graph = implementation(ref);
    if (!graph || !identifier) return -50;
    @autoreleasepool {
        @synchronized(graph) {
            MineCMIOGraphNode *node = graph->nodes[@(identifier)];
            if (!node) return graphBadNode;
            if (designation) *designation = node->designation;
            if (index) *index = node->index;
            if (description) *description = node->description;
            if (instance) *instance = node->legacyUnit;
            if (unit) *unit = node->audioUnit ? (void *)node->audioUnit : (void *)node->legacyUnit;
        }
    }
    return 0;
}

static OSStatus copyConnections(MineCMIOGraph *graph, CMIOGraphNode node, UInt32 capacity,
    CMIOGraphConnection *output, UInt32 *count) {
    if (count) *count = 0;
    if (!graph || !node) return -50;
    @autoreleasepool {
        @synchronized(graph) {
            if (!graph->nodes[@(node)]) return graphBadNode;
            const CMIOGraphConnection *edges = graph->connections.bytes;
            NSUInteger length = graph->connections.length / sizeof(*edges);
            UInt32 found = 0;
            for (NSUInteger n = 0; n < length && found < capacity; ++n) {
                if (edges[n].sourceNode != node && edges[n].destinationNode != node) continue;
                if (output) output[found] = edges[n];
                ++found;
            }
            if (count) *count = found;
        }
    }
    return 0;
}

OSStatus CMIOGraphCountNodeConnections(CMIOGraphRef graph, CMIOGraphNode node, UInt32 *count) {
    if (!count) return -50;
    return copyConnections(implementation(graph), node, UINT32_MAX, NULL, count);
}
OSStatus CMIOGraphGetNodeConnections(CMIOGraphRef graph, CMIOGraphNode node, UInt32 capacity,
    CMIOGraphConnection *output, UInt32 *count) {
    if (!output) return -50;
    return copyConnections(implementation(graph), node, capacity, output, count);
}

static BOOL hasPath(MineCMIOGraph *graph, CMIOGraphNode from, CMIOGraphNode to) {
    const CMIOGraphConnection *edges = graph->connections.bytes;
    NSUInteger length = graph->connections.length / sizeof(*edges);
    NSMutableSet *visited = [NSMutableSet set];
    NSMutableArray *pending = [NSMutableArray arrayWithObject:@(from)];
    while (pending.count) {
        NSNumber *node = [[pending.lastObject retain] autorelease];
        [pending removeLastObject];
        if (node.unsignedIntValue == to) return YES;
        if ([visited containsObject:node]) continue;
        [visited addObject:node];
        for (NSUInteger n = 0; n < length; ++n)
            if (edges[n].sourceNode == node.unsignedIntValue) [pending addObject:@(edges[n].destinationNode)];
    }
    return NO;
}

OSStatus CMIOGraphConnectNodeInput(CMIOGraphRef ref, CMIOGraphNode source, UInt32 output,
    CMIOGraphNode destination, UInt32 input) {
    MineCMIOGraph *graph = implementation(ref);
    if (!graph || !source || !destination) return -50;
    @autoreleasepool {
        @synchronized(graph) {
            if (graph->state != GraphIdle || graph->changing) return graphWrongState;
            if (!graph->nodes[@(source)] || !graph->nodes[@(destination)]) return graphBadNode;
            const CMIOGraphConnection *edges = graph->connections.bytes;
            NSUInteger length = graph->connections.length / sizeof(*edges);
            for (NSUInteger n = 0; n < length; ++n) {
                CMIOGraphConnection edge = edges[n];
                if (edge.destinationNode == destination && edge.destinationInput == input)
                    return edge.sourceNode == source && edge.sourceOutput == output ? 0 : graphWrongState;
            }
            if (hasPath(graph, destination, source)) return graphWrongState;
            CMIOGraphConnection edge = {source, output, destination, input, 0};
            [graph->connections appendBytes:&edge length:sizeof(edge)];
        }
    }
    return 0;
}

static UInt32 graphPropertySize(UInt32 scope, UInt32 property, UInt32 element, UInt32 qualifier) {
    if (scope || element || qualifier) return 0;
    switch (property) {
    case graphEndOfData: case graphRunning: case graphAllowsFormatChanges: return sizeof(Boolean);
    case graphOptions: return sizeof(CFDictionaryRef);
    default: return 0;
    }
}

static BOOL running(MineCMIOGraph *graph) {
    return graph->state == GraphRunning || graph->state == GraphPaused;
}

OSStatus CMIOGraphGetProperty(CMIOGraphRef ref, CMIOGraphNode identifier, UInt32 scope, UInt32 property,
    UInt32 element, UInt32 qualifier, void *output, UInt32 capacity, UInt32 *size) {
    if (size) *size = 0;
    MineCMIOGraph *graph = implementation(ref);
    if (!graph || (!output && !size)) return -50;
    @autoreleasepool {
        @synchronized(graph) {
            UInt32 length;
            if (identifier) {
                MineCMIOGraphNode *node = graph->nodes[@(identifier)];
                if (!node) return graphBadNode;
                if (!node->audioUnit) return kCMIOHardwareUnsupportedOperationError;
                OSStatus status = AudioUnitGetPropertyInfo(node->audioUnit, property, element, qualifier, &length, NULL);
                if (status) return status;
                if (size) *size = length;
                if (!output) return 0;
                if (capacity < length) return graphBadSize;
                return AudioUnitGetProperty(node->audioUnit, property, element, qualifier, output, &capacity);
            }
            length = graphPropertySize(scope, property, element, qualifier);
            if (!length) return scope ? -50 : graphUnknownProperty;
            if (size) *size = length;
            if (!output) return 0;
            if (capacity < length) return graphBadSize;
            if (property == graphOptions) {
                CFDictionaryRef value = graph->options ? (CFDictionaryRef)CFRetain(graph->options) : NULL;
                memcpy(output, &value, sizeof(value));
            } else {
                Boolean value = property == graphRunning ? running(graph) :
                    property == graphEndOfData ? graph->endOfData : graph->allowsFormatChanges;
                memcpy(output, &value, sizeof(value));
            }
        }
    }
    return 0;
}

static BOOL sameAddress(GraphAddress a, GraphAddress b) {
    return a.node == b.node && a.scope == b.scope && a.property == b.property &&
        a.element == b.element && a.qualifier == b.qualifier;
}

static void notifyProperty(CMIOGraphRef ref, MineCMIOGraph *graph, GraphAddress address) {
    CFRetain(ref);
    NSArray<MineCMIOGraphListener *> *listeners;
    @synchronized(graph) { listeners = [graph->listeners copy]; }
    for (MineCMIOGraphListener *entry in listeners) {
        if (!sameAddress(entry->address, address)) continue;
        @synchronized(graph) { if (![graph->listeners containsObject:entry]) continue; }
        entry->callback(entry->context, ref, address.node, address.scope, address.property,
                        address.element, address.qualifier);
    }
    [listeners release];
    CFRelease(ref);
}

OSStatus CMIOGraphSetProperty(CMIOGraphRef ref, CMIOGraphNode identifier, UInt32 scope, UInt32 property,
    UInt32 element, UInt32 qualifier, const void *value, UInt32 size) {
    MineCMIOGraph *graph = implementation(ref);
    if (!graph) return -50;
    @autoreleasepool {
        @synchronized(graph) {
            if (graph->changing) return graphWrongState;
            if (identifier) {
                MineCMIOGraphNode *node = graph->nodes[@(identifier)];
                if (!node) return graphBadNode;
                if (!node->audioUnit) return kCMIOHardwareUnsupportedOperationError;
                OSStatus status = AudioUnitSetProperty(node->audioUnit, property, element, qualifier, value, size);
                if (status) return status;
            } else {
                UInt32 length = graphPropertySize(scope, property, element, qualifier);
                if (!length) return scope ? -50 : graphUnknownProperty;
                if (property != graphAllowsFormatChanges && property != graphOptions) return graphReadOnly;
                if (size != length || (!value && property != graphOptions)) return graphBadSize;
                if (property == graphOptions) {
                    CFDictionaryRef options = NULL;
                    if (value) memcpy(&options, value, sizeof(options));
                    if (options && CFGetTypeID(options) != CFDictionaryGetTypeID()) return -50;
                    CFDictionaryRef copy = options ? CFDictionaryCreateCopy(NULL, options) : NULL;
                    if (options && !copy) return -108;
                    if (graph->options) CFRelease(graph->options);
                    graph->options = copy;
                } else {
                    Boolean enabled = *(const Boolean *)value != 0;
                    if (enabled == graph->allowsFormatChanges) return 0;
                    graph->allowsFormatChanges = enabled;
                }
            }
        }
        notifyProperty(ref, graph, (GraphAddress){identifier, scope, property, element, qualifier});
    }
    return 0;
}

static OSStatus updateListener(CMIOGraphRef ref, GraphAddress address, CMIOGraphPropertyListenerProc callback,
    void *context, BOOL add) {
    MineCMIOGraph *graph = implementation(ref);
    if (!graph || !callback) return -50;
    @autoreleasepool {
        @synchronized(graph) {
            if (address.node && !graph->nodes[@(address.node)]) return graphBadNode;
            if (!address.node && address.scope) return -50;
            for (MineCMIOGraphListener *entry in graph->listeners) {
                if (!sameAddress(entry->address, address) || entry->callback != callback || entry->context != context) continue;
                if (!add) [graph->listeners removeObjectIdenticalTo:entry];
                return 0;
            }
            if (!add) return -50;
            MineCMIOGraphListener *entry = [[MineCMIOGraphListener new] autorelease];
            entry->address = address;
            entry->callback = callback;
            entry->context = context;
            [graph->listeners addObject:entry];
        }
    }
    return 0;
}

OSStatus CMIOGraphAddPropertyListener(CMIOGraphRef graph, CMIOGraphNode node, UInt32 scope, UInt32 property,
    UInt32 element, UInt32 qualifier, CMIOGraphPropertyListenerProc callback, void *context) {
    return updateListener(graph, (GraphAddress){node, scope, property, element, qualifier}, callback, context, YES);
}
OSStatus CMIOGraphRemovePropertyListener(CMIOGraphRef graph, CMIOGraphNode node, UInt32 scope, UInt32 property,
    UInt32 element, UInt32 qualifier, CMIOGraphPropertyListenerProc callback, void *context) {
    return updateListener(graph, (GraphAddress){node, scope, property, element, qualifier}, callback, context, NO);
}

static OSStatus renderSource(void *context, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *timestamp,
    UInt32 bus, UInt32 frames, AudioBufferList *buffers) {
    return AudioUnitRender(context, flags, timestamp, bus, frames, buffers);
}

static OSStatus initializeNodes(MineCMIOGraph *graph, NSArray<MineCMIOGraphNode *> *nodes) {
    for (MineCMIOGraphNode *node in nodes)
        if (!node->audioUnit) return kCMIOHardwareUnsupportedOperationError;
    NSMutableArray *configured = [NSMutableArray array];
    NSMutableArray *initialized = [NSMutableArray array];
    NSMutableSet *upstream = [NSMutableSet set];
    const CMIOGraphConnection *edges = graph->connections.bytes;
    NSUInteger length = graph->connections.length / sizeof(*edges);
    OSStatus status = 0;
    for (NSUInteger n = 0; n < length; ++n) {
        CMIOGraphConnection edge = edges[n];
        MineCMIOGraphNode *source = graph->nodes[@(edge.sourceNode)];
        MineCMIOGraphNode *destination = graph->nodes[@(edge.destinationNode)];
        AudioStreamBasicDescription a = {0}, b = {0};
        UInt32 size = sizeof(a);
        status = AudioUnitGetProperty(source->audioUnit, kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Output, edge.sourceOutput, &a, &size);
        if (status) break;
        size = sizeof(b);
        status = AudioUnitGetProperty(destination->audioUnit, kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input, edge.destinationInput, &b, &size);
        if (status) break;
        if (memcmp(&a, &b, sizeof(a))) { status = kAudioUnitErr_FormatNotSupported; break; }
        AURenderCallbackStruct previous = {0};
        size = sizeof(previous);
        status = AudioUnitGetProperty(destination->audioUnit, kAudioUnitProperty_SetRenderCallback,
            kAudioUnitScope_Input, edge.destinationInput, &previous, &size);
        if (status) break;
        if (previous.inputProc && (previous.inputProc != renderSource || previous.inputProcRefCon != source->audioUnit)) {
            status = kAudioUnitErr_CannotDoInCurrentContext;
            break;
        }
        AURenderCallbackStruct callback = {renderSource, source->audioUnit};
        status = AudioUnitSetProperty(destination->audioUnit, kAudioUnitProperty_SetRenderCallback,
            kAudioUnitScope_Input, edge.destinationInput, &callback, sizeof(callback));
        if (status) break;
        [configured addObject:@(n)];
        [upstream addObject:@(edge.sourceNode)];
    }
    if (!status) {
        for (MineCMIOGraphNode *node in nodes) {
            status = AudioUnitInitialize(node->audioUnit);
            if (status) break;
            [initialized addObject:node];
        }
    }
    if (status) {
        for (MineCMIOGraphNode *node in initialized) AudioUnitUninitialize(node->audioUnit);
        for (NSNumber *item in configured) {
            CMIOGraphConnection edge = edges[item.unsignedIntegerValue];
            MineCMIOGraphNode *node = graph->nodes[@(edge.destinationNode)];
            AURenderCallbackStruct empty = {0};
            AudioUnitSetProperty(node->audioUnit, kAudioUnitProperty_SetRenderCallback,
                kAudioUnitScope_Input, edge.destinationInput, &empty, sizeof(empty));
        }
        return status;
    }
    NSMutableArray *outputs = [NSMutableArray array];
    for (MineCMIOGraphNode *node in nodes)
        if (![upstream containsObject:@(node->identifier)]) [outputs addObject:node];
    graph->outputs = [outputs copy];
    return 0;
}

typedef enum { Initialize, Uninitialize, Start, Stop, Pause, Resume } GraphAction;

static OSStatus applyGraphAction(MineCMIOGraph *graph, GraphAction action, GraphState previous) {
    if (action == Initialize) return initializeNodes(graph, graph->nodes.allValues);
    if (action == Uninitialize) {
        for (MineCMIOGraphNode *node in graph->nodes.allValues) {
            OSStatus status = AudioUnitUninitialize(node->audioUnit);
            if (status) return status;
        }
        [graph->outputs release];
        graph->outputs = nil;
        return 0;
    }
    if (previous == GraphPaused && action == Stop) return 0;
    BOOL start = action == Start || action == Resume;
    NSMutableArray *finished = [NSMutableArray array];
    for (MineCMIOGraphNode *node in graph->outputs) {
        OSStatus status = start ? AudioOutputUnitStart(node->audioUnit) : AudioOutputUnitStop(node->audioUnit);
        if (status) {
            for (MineCMIOGraphNode *completed in finished) {
                if (start) AudioOutputUnitStop(completed->audioUnit);
                else AudioOutputUnitStart(completed->audioUnit);
            }
            return status;
        }
        [finished addObject:node];
    }
    return 0;
}

static OSStatus changeState(CMIOGraphRef ref, GraphAction action) {
    MineCMIOGraph *graph = implementation(ref);
    if (!graph) return -50;
    @autoreleasepool {
        GraphState previous, next;
        @synchronized(graph) {
            if (graph->changing) return graphWrongState;
            previous = graph->state;
            switch (action) {
            case Initialize: if (previous != GraphIdle) return graphWrongState; next = GraphInitialized; break;
            case Uninitialize: if (previous != GraphInitialized) return graphWrongState; next = GraphIdle; break;
            case Start: if (previous != GraphInitialized) return graphWrongState; next = GraphRunning; break;
            case Stop:
                if (!running(graph)) return graphWrongState;
                next = GraphInitialized;
                break;
            case Pause: if (previous != GraphRunning) return graphWrongState; next = GraphPaused; break;
            case Resume: if (previous != GraphPaused) return graphWrongState; next = GraphRunning; break;
            }
            graph->changing = YES;
        }
        OSStatus status = applyGraphAction(graph, action, previous);
        BOOL notifyRunning = NO, notifyEnd = NO;
        @synchronized(graph) {
            if (!status) {
                BOOL wasRunning = running(graph);
                graph->state = next;
                notifyRunning = wasRunning != running(graph);
                if (action == Start || action == Uninitialize) {
                    notifyEnd = graph->endOfData;
                    graph->endOfData = 0;
                }
            }
            graph->changing = NO;
        }
        if (notifyRunning || notifyEnd) {
            CFRetain(ref);
            if (notifyRunning) notifyProperty(ref, graph, (GraphAddress){.property = graphRunning});
            if (notifyEnd) notifyProperty(ref, graph, (GraphAddress){.property = graphEndOfData});
            CFRelease(ref);
        }
        return status;
    }
}

OSStatus CMIOGraphInitialize(CMIOGraphRef graph) { return changeState(graph, Initialize); }
OSStatus CMIOGraphUninitialize(CMIOGraphRef graph) { return changeState(graph, Uninitialize); }
OSStatus CMIOGraphStart(CMIOGraphRef graph) { return changeState(graph, Start); }
OSStatus CMIOGraphStop(CMIOGraphRef graph) { return changeState(graph, Stop); }
OSStatus CMIOGraphPause(CMIOGraphRef graph) { return changeState(graph, Pause); }
OSStatus CMIOGraphResume(CMIOGraphRef graph) { return changeState(graph, Resume); }
