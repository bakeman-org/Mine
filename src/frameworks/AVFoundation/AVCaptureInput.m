/* SPDX-License-Identifier: MIT -- device-bound input ports with owned metadata connections. */
#import "MineAVScreenCaptureInternal.h"

@interface AVCaptureInput (MinePort)
- (CMFormatDescriptionRef)mineCurrentDescription;
@end
@interface AVCaptureInputPort ()
- (instancetype)mineInitWithInput:(AVCaptureInput *)input mediaType:(AVMediaType)type;
- (void)mineDetach;
@end
@implementation AVCaptureInputPort {
    AVCaptureInput *_input;
    AVMediaType _type;
    NSHashTable<AVCaptureConnection *> *_connections;
    BOOL _enabled;
}
- (instancetype)mineInitWithInput:(AVCaptureInput *)input mediaType:(AVMediaType)type {
    if ((self=[super init])) { _input=input;_type=[type copy];_enabled=YES; }return self;
}
- (AVCaptureInput *)input { return _input; }
- (AVMediaType)mediaType { return _type; }
- (CMFormatDescriptionRef)formatDescription {
    return [_input respondsToSelector:@selector(mineCurrentDescription)]?[_input mineCurrentDescription]:NULL;
}
- (BOOL)isEnabled { @synchronized(self) { return _enabled; } }
- (void)setEnabled:(BOOL)value {
    NSArray *connections;
    @synchronized(self) {
        if (_enabled==!!value) return;
        _enabled=!!value;
        connections=[_connections.allObjects retain];
    }
    for (AVCaptureConnection *connection in connections) [connection minePortStateChanged];
    [connections release];
}
- (void)mineRegisterCaptureConnection:(AVCaptureConnection *)connection {
    @synchronized(self) {
        if (!_connections) _connections=[[NSHashTable weakObjectsHashTable] retain];
        [_connections addObject:connection];
    }
}
- (void)mineUnregisterCaptureConnection:(AVCaptureConnection *)connection {
    @synchronized(self) { [_connections removeObject:connection]; }
}
- (void)mineDetach { _input=nil; }
- (void)dealloc { [_connections release];[_type release];[super dealloc]; }
@end
@implementation AVCaptureInput
- (instancetype)init {
    if ([self class]==AVCaptureInput.class) {
        [self release];MineAVCaptureRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"AVCaptureInput requires a concrete input source."]);return nil;
    }
    return [super init];
}
- (NSArray *)ports { MineAVCaptureRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"Capture input subclass must implement ports."]);return nil; }
@end
@implementation AVCaptureDeviceInput {
    AVCaptureDevice *_device;
    NSArray *_ports;
    void *_native;
    CMVideoFormatDescriptionRef _description;
    mine_capture_video_format _current;
}
+ (instancetype)deviceInputWithDevice:(AVCaptureDevice *)device error:(NSError **)error {
    return [[[self alloc] initWithDevice:device error:error] autorelease];
}
- (instancetype)init { [self release];MineAVCaptureRaise(NSInvalidArgumentException,[NSString stringWithFormat:@"A capture device is required."]);return nil; }
- (instancetype)initWithDevice:(AVCaptureDevice *)device error:(NSError **)error {
    if (error) *error=nil;
    if ((self=[super init])) {
        int32_t status=MINE_CAPTURE_INVALID;
        if ([device isKindOfClass:AVCaptureDevice.class]) {
            if([device mineCaptureKind]==MINE_CAPTURE_AUDIO){
                mine_capture_audio_format audio={0};status=mine_host_capture_audio_info(device.uniqueID.UTF8String,&audio);
                if(!status){AudioStreamBasicDescription asbd={audio.rate,kAudioFormatLinearPCM,kAudioFormatFlagIsFloat|kAudioFormatFlagIsPacked,audio.channels*4,1,audio.channels*4,audio.channels,32,0};
                    status=CMAudioFormatDescriptionCreate(NULL,&asbd,0,NULL,0,NULL,NULL,(CMAudioFormatDescriptionRef *)&_description)?MINE_CAPTURE_MEMORY:0;}
            }else status=mine_host_capture_video_open(device.uniqueID.UTF8String,&_native,&_current);
        }
        if (!status && [device mineCaptureKind]==MINE_CAPTURE_VIDEO && CMVideoFormatDescriptionCreate(NULL,_current.pixel_format,_current.width,_current.height,NULL,&_description)) status=MINE_CAPTURE_MEMORY;
        if (status) { if (error) *error=MineCaptureError(status,device,@"Create capture device input");[self release];return nil; }
        _device=[device retain];AVCaptureInputPort *port=[[AVCaptureInputPort alloc] mineInitWithInput:self mediaType:[device mineCaptureKind]==MINE_CAPTURE_AUDIO?AVMediaTypeAudio:AVMediaTypeVideo];
        _ports=[[NSArray alloc] initWithObjects:&port count:1];[port release];
    }
    return self;
}
- (AVCaptureDevice *)device { return _device; }
- (NSString *)mineAudioIdentifier { return [_device mineCaptureKind]==MINE_CAPTURE_AUDIO?_device.uniqueID:nil; }
- (NSString *)mineVideoIdentifier { return [_device mineCaptureKind]==MINE_CAPTURE_VIDEO?_device.uniqueID:nil; }
- (int32_t)mineProbeVideo:(mine_capture_video_format *)format {
    return mine_host_capture_video_stream_probe(self.mineVideoIdentifier.UTF8String,format);
}
- (NSArray *)ports { return _ports; }
- (CMFormatDescriptionRef)mineCurrentDescription {
    @synchronized(self) {
        if([_device mineCaptureKind]==MINE_CAPTURE_AUDIO)return _description;
        mine_capture_video_format value={0};
        if (mine_host_capture_video_current(_native,&value)) return NULL;
        if (value.width!=_current.width || value.height!=_current.height || value.pixel_format!=_current.pixel_format) {
            CMVideoFormatDescriptionRef next=NULL;
            if (CMVideoFormatDescriptionCreate(NULL,value.pixel_format,value.width,value.height,NULL,&next)) return NULL;
            CFRelease(_description);_description=next;_current=value;
        }
        return _description;
    }
}
- (void)dealloc {
    for (AVCaptureInputPort *port in _ports) [port mineDetach];
    [_ports release];[_device release];if (_description) CFRelease(_description);
    if (_native) mine_host_capture_video_close(_native);[super dealloc];
}
@end
