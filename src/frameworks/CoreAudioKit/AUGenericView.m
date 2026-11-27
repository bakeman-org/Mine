/* SPDX-License-Identifier: MIT */
#import <CoreAudioKit/CoreAudioKit.h>
#import <AppKit/NSSlider.h>
#import <AppKit/NSTextField.h>
#include <stdlib.h>

static const CGFloat viewWidth = 420;
static const CGFloat rowHeight = 32;

@implementation AUGenericView {
    AudioUnit _audioUnit;
    AUGenericViewDisplayFlags _flags;
    BOOL _showsExpertParameters;
    NSView *_content;
}
- (instancetype)initWithAudioUnit:(AudioUnit)unit {
    return [self initWithAudioUnit:unit displayFlags:AUViewTitleDisplayFlag |
        AUViewPropertiesDisplayFlag | AUViewParametersDisplayFlag];
}

- (instancetype)initWithAudioUnit:(AudioUnit)unit displayFlags:(AUGenericViewDisplayFlags)flags {
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, viewWidth, 1)])) return nil;
    if (AudioUnitGetPropertyInfo(unit, kAudioUnitProperty_ParameterList,
                                 kAudioUnitScope_Global, 0, NULL, NULL)) {
        [self release];
        return nil;
    }
    _audioUnit = unit;
    _flags = flags;
    [self rebuildControls];
    return self;
}

- (void)dealloc {
    [_content release];
    [super dealloc];
}

- (AudioUnit)audioUnit { return _audioUnit; }
- (BOOL)showsExpertParameters { return _showsExpertParameters; }

- (void)setShowsExpertParameters:(BOOL)show {
    if (_showsExpertParameters == show) return;
    _showsExpertParameters = show;
    if (_audioUnit && (_flags & AUViewParametersDisplayFlag)) [self rebuildControls];
}

- (void)addLabel:(NSString *)name atRow:(CGFloat)row width:(CGFloat)labelWidth {
    NSTextField *label = [NSTextField labelWithString:name];
    label.frame = NSMakeRect(12, row + 5, labelWidth, 22);
    [_content addSubview:label];
}

- (CGFloat)addParameter:(AudioUnitParameterID)parameter atRow:(CGFloat)row {
    AudioUnitParameterInfo info;
    UInt32 bytes = sizeof(info);
    if (AudioUnitGetProperty(_audioUnit, kAudioUnitProperty_ParameterInfo, kAudioUnitScope_Global,
                             parameter, &info, &bytes)) return row;
    BOOL named = (info.flags & kAudioUnitParameterFlag_HasCFNameString) && info.cfNameString;
    BOOL expert = (info.flags & kAudioUnitParameterFlag_ExpertMode) != 0;
    AudioUnitParameterValue value;
    if ((!expert || _showsExpertParameters) && (info.flags & kAudioUnitParameterFlag_IsReadable) &&
        !AudioUnitGetParameter(_audioUnit, parameter, kAudioUnitScope_Global, 0, &value)) {
        NSString *label = named ? (NSString *)info.cfNameString : [NSString stringWithFormat:@"Parameter %u", parameter];
        [self addLabel:label atRow:row width:120];
        NSSlider *slider = [[[NSSlider alloc] initWithFrame:NSMakeRect(140, row + 3, 260, 25)] autorelease];
        slider.minValue = info.minValue;
        slider.maxValue = info.maxValue;
        slider.doubleValue = value;
        slider.tag = parameter;
        slider.enabled = (info.flags & kAudioUnitParameterFlag_IsWritable) != 0;
        slider.continuous = YES;
        slider.target = self;
        slider.action = @selector(parameterChanged:);
        [_content addSubview:slider];
        row += rowHeight;
    }
    if (named && (info.flags & kAudioUnitParameterFlag_CFNameRelease)) CFRelease(info.cfNameString);
    return row;
}

- (void)rebuildControls {
    [_content removeFromSuperview];
    [_content release];
    _content = [[NSView alloc] initWithFrame:NSZeroRect];
    CGFloat row = 0;
    if (_flags & AUViewParametersDisplayFlag) {
        UInt32 bytes = 0;
        if (!AudioUnitGetPropertyInfo(_audioUnit, kAudioUnitProperty_ParameterList,
                                      kAudioUnitScope_Global, 0, &bytes, NULL) && bytes) {
            AudioUnitParameterID *list = malloc(bytes);
            if (list && !AudioUnitGetProperty(_audioUnit, kAudioUnitProperty_ParameterList,
                                              kAudioUnitScope_Global, 0, list, &bytes)) {
                for (UInt32 i = 0; i < bytes / sizeof(*list); ++i) row = [self addParameter:list[i] atRow:row];
            }
            free(list);
        }
    }
    if (_flags & AUViewPropertiesDisplayFlag) {
        AudioStreamBasicDescription format;
        UInt32 bytes = sizeof(format);
        if (!AudioUnitGetProperty(_audioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input,
                                  0, &format, &bytes)) {
            [self addLabel:[NSString stringWithFormat:@"%.0f Hz · %u channels", format.mSampleRate,
                                                       format.mChannelsPerFrame]
                     atRow:row width:396];
            row += rowHeight;
        }
    }
    if (_flags & AUViewTitleDisplayFlag) {
        [self addLabel:@"Audio Unit" atRow:row width:396];
        row += rowHeight;
    }
    NSSize size = NSMakeSize(viewWidth, row ? row : 1);
    [_content setFrameSize:size];
    [self setFrameSize:size];
    [self addSubview:_content];
}

- (void)refreshSlider:(NSSlider *)slider {
    AudioUnitParameterValue value;
    if (!AudioUnitGetParameter(_audioUnit, (AudioUnitParameterID)slider.tag, kAudioUnitScope_Global, 0, &value) &&
        slider.doubleValue != value) slider.doubleValue = value;
}

- (void)parameterChanged:(NSSlider *)slider {
    AudioUnitSetParameter(_audioUnit, (AudioUnitParameterID)slider.tag, kAudioUnitScope_Global, 0,
                          (AudioUnitParameterValue)slider.doubleValue, 0);
    [self refreshSlider:slider];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    for (NSView *view in _content.subviews)
        if ([view isKindOfClass:NSSlider.class]) [self refreshSlider:(NSSlider *)view];
}
@end
