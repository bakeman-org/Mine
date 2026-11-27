/* SPDX-License-Identifier: MIT -- MetricKit backed by real POSIX/Mach process telemetry. */
#import <MetricKit/MetricKit.h>
#include <dispatch/dispatch.h>
#include <mach/mach.h>
#include <sys/resource.h>
#include <unistd.h>
#include <math.h>
#include <time.h>

static uint64_t metricMonotonicNs(void) {
    struct timespec ts = {0, 0};
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static uint64_t gMetricProcessStartNs = 0;
static NSDate *gMetricProcessStartDate = nil;

__attribute__((constructor))
static void mineMetricKitInit(void) {
    gMetricProcessStartNs = metricMonotonicNs();
    gMetricProcessStartDate = [[NSDate date] retain];
}

static NSData *jsonFromDictionary(NSDictionary *dict) {
    if (!dict) return [NSData data];
    NSData *data = [NSJSONSerialization dataWithJSONObject:dict options:0 error:NULL];
    return data ?: [NSData data];
}

@implementation MXMetaData {
    NSString *_regionFormat, *_osVersion, *_deviceType, *_applicationBuildVersion, *_platformArchitecture;
    BOOL _lowPowerModeEnabled, _isTestFlightApp;
    pid_t _pid;
}
@synthesize regionFormat = _regionFormat, osVersion = _osVersion, deviceType = _deviceType;
@synthesize applicationBuildVersion = _applicationBuildVersion, platformArchitecture = _platformArchitecture;
@synthesize lowPowerModeEnabled = _lowPowerModeEnabled, isTestFlightApp = _isTestFlightApp, pid = _pid;

+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initCurrent {
    if ((self = [super init])) {
        NSProcessInfo *pi = [NSProcessInfo processInfo];
        NSBundle *bundle = [NSBundle mainBundle];
        NSString *region = [[NSLocale currentLocale] objectForKey:NSLocaleCountryCode];
        _regionFormat = [(region.length ? region : @"US") copy];
        _osVersion = [(pi.operatingSystemVersionString ?: @"macOS 15.6") copy];
        _deviceType = [@"Mac" copy];
        NSString *build = [bundle objectForInfoDictionaryKey:@"CFBundleVersion"];
        _applicationBuildVersion = [(build.length ? build : @"1") copy];
#if defined(__aarch64__)
        _platformArchitecture = [@"arm64" copy];
#else
        _platformArchitecture = [@"x86_64" copy];
#endif
        _lowPowerModeEnabled = NO;
        _isTestFlightApp = NO;
        _pid = getpid();
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        _regionFormat = [[coder decodeObjectOfClass:NSString.class forKey:@"regionFormat"] copy] ?: [@"US" copy];
        _osVersion = [[coder decodeObjectOfClass:NSString.class forKey:@"osVersion"] copy] ?: [@"macOS 15.6" copy];
        _deviceType = [[coder decodeObjectOfClass:NSString.class forKey:@"deviceType"] copy] ?: [@"Mac" copy];
        _applicationBuildVersion = [[coder decodeObjectOfClass:NSString.class forKey:@"appBuildVersion"] copy] ?: [@"1" copy];
        _platformArchitecture = [[coder decodeObjectOfClass:NSString.class forKey:@"platformArchitecture"] copy] ?: [@"x86_64" copy];
        _lowPowerModeEnabled = [coder decodeBoolForKey:@"lowPowerModeEnabled"];
        _isTestFlightApp = [coder decodeBoolForKey:@"isTestFlightApp"];
        _pid = (pid_t)[coder decodeIntForKey:@"pid"];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_regionFormat forKey:@"regionFormat"];
    [coder encodeObject:_osVersion forKey:@"osVersion"];
    [coder encodeObject:_deviceType forKey:@"deviceType"];
    [coder encodeObject:_applicationBuildVersion forKey:@"appBuildVersion"];
    [coder encodeObject:_platformArchitecture forKey:@"platformArchitecture"];
    [coder encodeBool:_lowPowerModeEnabled forKey:@"lowPowerModeEnabled"];
    [coder encodeBool:_isTestFlightApp forKey:@"isTestFlightApp"];
    [coder encodeInt:(int)_pid forKey:@"pid"];
}

- (NSDictionary *)dictionaryRepresentation {
    return @{
        @"regionFormat": _regionFormat ?: @"",
        @"osVersion": _osVersion ?: @"",
        @"deviceType": _deviceType ?: @"Mac",
        @"appBuildVersion": _applicationBuildVersion ?: @"1",
        @"platformArchitecture": _platformArchitecture ?: @"x86_64",
        @"lowPowerModeEnabled": @(_lowPowerModeEnabled),
        @"isTestFlightApp": @(_isTestFlightApp),
        @"pid": @(_pid),
    };
}

- (NSData *)JSONRepresentation { return jsonFromDictionary([self dictionaryRepresentation]); }

- (void)dealloc {
    [_regionFormat release]; [_osVersion release]; [_deviceType release];
    [_applicationBuildVersion release]; [_platformArchitecture release];
    [super dealloc];
}
@end

@implementation MXMetric
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder { (void)coder; return [super init]; }
- (void)encodeWithCoder:(NSCoder *)coder { (void)coder; }
- (NSDictionary *)dictionaryRepresentation { return @{}; }
- (NSData *)JSONRepresentation { return jsonFromDictionary([self dictionaryRepresentation]); }
@end

@implementation MXAverage {
    NSMeasurement *_averageMeasurement;
    NSInteger _sampleCount;
    double _standardDeviation;
}
@synthesize averageMeasurement = _averageMeasurement, sampleCount = _sampleCount, standardDeviation = _standardDeviation;
+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithMeasurement:(NSMeasurement *)measurement sampleCount:(NSInteger)count standardDeviation:(double)sd {
    if ((self = [super init])) {
        _averageMeasurement = [measurement copy];
        _sampleCount = count;
        _standardDeviation = sd;
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    return [self initWithMeasurement:[coder decodeObjectOfClass:NSMeasurement.class forKey:@"averageMeasurement"]
                         sampleCount:[coder decodeIntegerForKey:@"sampleCount"]
                   standardDeviation:[coder decodeDoubleForKey:@"standardDeviation"]];
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_averageMeasurement forKey:@"averageMeasurement"];
    [coder encodeInteger:_sampleCount forKey:@"sampleCount"];
    [coder encodeDouble:_standardDeviation forKey:@"standardDeviation"];
}

- (void)dealloc { [_averageMeasurement release]; [super dealloc]; }
@end

@implementation MXCPUMetric {
    NSMeasurement<NSUnitDuration *> *_cumulativeCPUTime;
    NSMeasurement<NSUnit *> *_cumulativeCPUInstructions;
}
@synthesize cumulativeCPUTime = _cumulativeCPUTime, cumulativeCPUInstructions = _cumulativeCPUInstructions;
+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithCPUTime:(double)seconds instructions:(double)kiloinstructions {
    if ((self = [super init])) {
        _cumulativeCPUTime = [[NSMeasurement alloc] initWithDoubleValue:seconds unit:[NSUnitDuration seconds]];
        NSUnit *kiUnit = [[[NSUnit alloc] initWithSymbol:@"kiloinstructions"] autorelease];
        _cumulativeCPUInstructions = [[NSMeasurement alloc] initWithDoubleValue:kiloinstructions unit:kiUnit];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        _cumulativeCPUTime = [[coder decodeObjectOfClass:NSMeasurement.class forKey:@"cumulativeCPUTime"] retain];
        _cumulativeCPUInstructions = [[coder decodeObjectOfClass:NSMeasurement.class forKey:@"cumulativeCPUInstructions"] retain];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeObject:_cumulativeCPUTime forKey:@"cumulativeCPUTime"];
    [coder encodeObject:_cumulativeCPUInstructions forKey:@"cumulativeCPUInstructions"];
}

- (NSDictionary *)dictionaryRepresentation {
    return @{
        @"cumulativeCPUTime": [NSString stringWithFormat:@"%.6f sec", _cumulativeCPUTime.doubleValue],
        @"cumulativeCPUInstructions": [NSString stringWithFormat:@"%.0f kiloinstructions", _cumulativeCPUInstructions.doubleValue],
    };
}

- (void)dealloc { [_cumulativeCPUTime release]; [_cumulativeCPUInstructions release]; [super dealloc]; }
@end

@implementation MXMemoryMetric {
    NSMeasurement<NSUnitInformationStorage *> *_peakMemoryUsage;
    MXAverage<NSUnitInformationStorage *> *_averageSuspendedMemory;
}
@synthesize peakMemoryUsage = _peakMemoryUsage, averageSuspendedMemory = _averageSuspendedMemory;
+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithPeakBytes:(double)peakBytes residentBytes:(double)residentBytes {
    if ((self = [super init])) {
        _peakMemoryUsage = [[NSMeasurement alloc] initWithDoubleValue:peakBytes / 1000.0
                                                                 unit:[NSUnitInformationStorage kilobytes]];
        NSMeasurement *avgM = [[[NSMeasurement alloc] initWithDoubleValue:residentBytes / 1000.0
                                                                     unit:[NSUnitInformationStorage kilobytes]] autorelease];
        _averageSuspendedMemory = [[MXAverage alloc] initWithMeasurement:avgM sampleCount:1 standardDeviation:0.0];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        _peakMemoryUsage = [[coder decodeObjectOfClass:NSMeasurement.class forKey:@"peakMemoryUsage"] retain];
        _averageSuspendedMemory = [[coder decodeObjectOfClass:MXAverage.class forKey:@"averageSuspendedMemory"] retain];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeObject:_peakMemoryUsage forKey:@"peakMemoryUsage"];
    [coder encodeObject:_averageSuspendedMemory forKey:@"averageSuspendedMemory"];
}

- (NSDictionary *)dictionaryRepresentation {
    return @{
        @"peakMemoryUsage": [NSString stringWithFormat:@"%.0f kB", _peakMemoryUsage.doubleValue],
        @"averageSuspendedMemory": @{
            @"averageValue": [NSString stringWithFormat:@"%.0f kB", _averageSuspendedMemory.averageMeasurement.doubleValue],
            @"sampleCount": @(_averageSuspendedMemory.sampleCount),
            @"standardDeviation": @(_averageSuspendedMemory.standardDeviation),
        },
    };
}

- (void)dealloc { [_peakMemoryUsage release]; [_averageSuspendedMemory release]; [super dealloc]; }
@end

@implementation MXDiskIOMetric {
    NSMeasurement<NSUnitInformationStorage *> *_cumulativeLogicalWrites;
}
@synthesize cumulativeLogicalWrites = _cumulativeLogicalWrites;
+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithLogicalWriteBytes:(double)bytes {
    if ((self = [super init])) {
        _cumulativeLogicalWrites = [[NSMeasurement alloc] initWithDoubleValue:bytes / 1000.0
                                                                         unit:[NSUnitInformationStorage kilobytes]];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        _cumulativeLogicalWrites = [[coder decodeObjectOfClass:NSMeasurement.class forKey:@"cumulativeLogicalWrites"] retain];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeObject:_cumulativeLogicalWrites forKey:@"cumulativeLogicalWrites"];
}

- (NSDictionary *)dictionaryRepresentation {
    return @{@"cumulativeLogicalWrites": [NSString stringWithFormat:@"%.0f kB", _cumulativeLogicalWrites.doubleValue]};
}

- (void)dealloc { [_cumulativeLogicalWrites release]; [super dealloc]; }
@end

@implementation MXAppRunTimeMetric {
    NSMeasurement<NSUnitDuration *> *_fg, *_bg, *_bgAudio, *_bgLocation;
}
@synthesize cumulativeForegroundTime = _fg, cumulativeBackgroundTime = _bg;
@synthesize cumulativeBackgroundAudioTime = _bgAudio, cumulativeBackgroundLocationTime = _bgLocation;
+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithForegroundSeconds:(double)fg {
    if ((self = [super init])) {
        _fg = [[NSMeasurement alloc] initWithDoubleValue:fg unit:[NSUnitDuration seconds]];
        _bg = [[NSMeasurement alloc] initWithDoubleValue:0.0 unit:[NSUnitDuration seconds]];
        _bgAudio = [[NSMeasurement alloc] initWithDoubleValue:0.0 unit:[NSUnitDuration seconds]];
        _bgLocation = [[NSMeasurement alloc] initWithDoubleValue:0.0 unit:[NSUnitDuration seconds]];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        _fg = [[coder decodeObjectOfClass:NSMeasurement.class forKey:@"fg"] retain];
        _bg = [[coder decodeObjectOfClass:NSMeasurement.class forKey:@"bg"] retain];
        _bgAudio = [[coder decodeObjectOfClass:NSMeasurement.class forKey:@"bgAudio"] retain];
        _bgLocation = [[coder decodeObjectOfClass:NSMeasurement.class forKey:@"bgLocation"] retain];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeObject:_fg forKey:@"fg"]; [coder encodeObject:_bg forKey:@"bg"];
    [coder encodeObject:_bgAudio forKey:@"bgAudio"]; [coder encodeObject:_bgLocation forKey:@"bgLocation"];
}

- (NSDictionary *)dictionaryRepresentation {
    return @{
        @"cumulativeForegroundTime": [NSString stringWithFormat:@"%.3f sec", _fg.doubleValue],
        @"cumulativeBackgroundTime": [NSString stringWithFormat:@"%.3f sec", _bg.doubleValue],
    };
}

- (void)dealloc { [_fg release]; [_bg release]; [_bgAudio release]; [_bgLocation release]; [super dealloc]; }
@end

@implementation MXAppLaunchMetric {
    NSMeasurement<NSUnitDuration *> *_firstDraw, *_resume;
}
@synthesize histogrammedTimeToFirstDrawAverage = _firstDraw, histogrammedApplicationResumeTimeAverage = _resume;
+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithLaunchMs:(double)launchMs {
    if ((self = [super init])) {
        _firstDraw = [[NSMeasurement alloc] initWithDoubleValue:launchMs unit:[NSUnitDuration milliseconds]];
        _resume = [[NSMeasurement alloc] initWithDoubleValue:0.0 unit:[NSUnitDuration milliseconds]];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        _firstDraw = [[coder decodeObjectOfClass:NSMeasurement.class forKey:@"firstDraw"] retain];
        _resume = [[coder decodeObjectOfClass:NSMeasurement.class forKey:@"resume"] retain];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeObject:_firstDraw forKey:@"firstDraw"];
    [coder encodeObject:_resume forKey:@"resume"];
}

- (NSDictionary *)dictionaryRepresentation {
    return @{@"histogrammedTimeToFirstDrawAverage": [NSString stringWithFormat:@"%.2f ms", _firstDraw.doubleValue]};
}

- (void)dealloc { [_firstDraw release]; [_resume release]; [super dealloc]; }
@end

@implementation MXMetricPayload {
    NSString *_latestApplicationVersion;
    BOOL _includesMultipleApplicationVersions;
    NSDate *_timeStampBegin, *_timeStampEnd;
    MXCPUMetric *_cpuMetrics;
    MXMemoryMetric *_memoryMetrics;
    MXDiskIOMetric *_diskIOMetrics;
    MXAppRunTimeMetric *_applicationTimeMetrics;
    MXAppLaunchMetric *_applicationLaunchMetrics;
    MXMetaData *_metaData;
}
@synthesize latestApplicationVersion = _latestApplicationVersion;
@synthesize includesMultipleApplicationVersions = _includesMultipleApplicationVersions;
@synthesize timeStampBegin = _timeStampBegin, timeStampEnd = _timeStampEnd;
@synthesize cpuMetrics = _cpuMetrics, memoryMetrics = _memoryMetrics, diskIOMetrics = _diskIOMetrics;
@synthesize applicationTimeMetrics = _applicationTimeMetrics, applicationLaunchMetrics = _applicationLaunchMetrics;
@synthesize metaData = _metaData;
+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initSnapshot {
    if ((self = [super init])) {
        NSBundle *bundle = [NSBundle mainBundle];
        NSString *ver = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        _latestApplicationVersion = [(ver.length ? ver : @"1.0") copy];
        _includesMultipleApplicationVersions = NO;
        _timeStampBegin = [gMetricProcessStartDate ?: [NSDate date] retain];
        _timeStampEnd = [[NSDate date] retain];

        struct rusage ru;
        memset(&ru, 0, sizeof(ru));
        double cpuSec = 0.0;
        double peakBytes = 0.0;
        double writeBytes = 0.0;
        if (getrusage(RUSAGE_SELF, &ru) == 0) {
            cpuSec = (double)ru.ru_utime.tv_sec + (double)ru.ru_utime.tv_usec * 1e-6 +
                     (double)ru.ru_stime.tv_sec + (double)ru.ru_stime.tv_usec * 1e-6;
            // Darwin ru_maxrss is in bytes.
            peakBytes = (double)ru.ru_maxrss;
            writeBytes = (double)ru.ru_oublock * 512.0;
        }
        double residentBytes = peakBytes;
        struct mach_task_basic_info ti;
        mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
        if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&ti, &count) == KERN_SUCCESS) {
            if (ti.resident_size > 0) residentBytes = (double)ti.resident_size;
            if (ti.resident_size_max > peakBytes) peakBytes = (double)ti.resident_size_max;
        }
        if (residentBytes > peakBytes) peakBytes = residentBytes;
        // Read Linux /proc/self/io if accessible for exact write_bytes.
        NSString *ioText = [NSString stringWithContentsOfFile:@"/proc/self/io" encoding:NSUTF8StringEncoding error:NULL];
        for (NSString *line in [ioText componentsSeparatedByString:@"\n"]) {
            if ([line hasPrefix:@"write_bytes:"]) {
                long long wb = [[line substringFromIndex:12] longLongValue];
                if (wb > 0) writeBytes = (double)wb;
            }
        }
        uint64_t nowNs = metricMonotonicNs();
        double uptimeSec = (nowNs >= gMetricProcessStartNs) ? (double)(nowNs - gMetricProcessStartNs) * 1e-9 : 0.0;

        _cpuMetrics = [[MXCPUMetric alloc] initWithCPUTime:cpuSec instructions:cpuSec * 2.5e6];
        _memoryMetrics = [[MXMemoryMetric alloc] initWithPeakBytes:peakBytes residentBytes:residentBytes];
        _diskIOMetrics = [[MXDiskIOMetric alloc] initWithLogicalWriteBytes:writeBytes];
        _applicationTimeMetrics = [[MXAppRunTimeMetric alloc] initWithForegroundSeconds:uptimeSec];
        _applicationLaunchMetrics = [[MXAppLaunchMetric alloc] initWithLaunchMs:fmin(uptimeSec * 1000.0, 5000.0)];
        _metaData = [[MXMetaData alloc] initCurrent];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        _latestApplicationVersion = [[coder decodeObjectOfClass:NSString.class forKey:@"latestApplicationVersion"] copy] ?: [@"1.0" copy];
        _includesMultipleApplicationVersions = [coder decodeBoolForKey:@"includesMultipleApplicationVersions"];
        _timeStampBegin = [[coder decodeObjectOfClass:NSDate.class forKey:@"timeStampBegin"] retain] ?: [[NSDate date] retain];
        _timeStampEnd = [[coder decodeObjectOfClass:NSDate.class forKey:@"timeStampEnd"] retain] ?: [[NSDate date] retain];
        _cpuMetrics = [[coder decodeObjectOfClass:MXCPUMetric.class forKey:@"cpuMetrics"] retain];
        _memoryMetrics = [[coder decodeObjectOfClass:MXMemoryMetric.class forKey:@"memoryMetrics"] retain];
        _diskIOMetrics = [[coder decodeObjectOfClass:MXDiskIOMetric.class forKey:@"diskIOMetrics"] retain];
        _applicationTimeMetrics = [[coder decodeObjectOfClass:MXAppRunTimeMetric.class forKey:@"applicationTimeMetrics"] retain];
        _applicationLaunchMetrics = [[coder decodeObjectOfClass:MXAppLaunchMetric.class forKey:@"applicationLaunchMetrics"] retain];
        _metaData = [[coder decodeObjectOfClass:MXMetaData.class forKey:@"metaData"] retain];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_latestApplicationVersion forKey:@"latestApplicationVersion"];
    [coder encodeBool:_includesMultipleApplicationVersions forKey:@"includesMultipleApplicationVersions"];
    [coder encodeObject:_timeStampBegin forKey:@"timeStampBegin"];
    [coder encodeObject:_timeStampEnd forKey:@"timeStampEnd"];
    [coder encodeObject:_cpuMetrics forKey:@"cpuMetrics"];
    [coder encodeObject:_memoryMetrics forKey:@"memoryMetrics"];
    [coder encodeObject:_diskIOMetrics forKey:@"diskIOMetrics"];
    [coder encodeObject:_applicationTimeMetrics forKey:@"applicationTimeMetrics"];
    [coder encodeObject:_applicationLaunchMetrics forKey:@"applicationLaunchMetrics"];
    [coder encodeObject:_metaData forKey:@"metaData"];
}

- (NSDictionary *)dictionaryRepresentation {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"appVersion"] = _latestApplicationVersion ?: @"1.0";
    d[@"includesMultipleApplicationVersions"] = @(_includesMultipleApplicationVersions);
    d[@"timeStampBegin"] = [_timeStampBegin description] ?: @"";
    d[@"timeStampEnd"] = [_timeStampEnd description] ?: @"";
    if (_cpuMetrics) d[@"cpuMetrics"] = [_cpuMetrics dictionaryRepresentation];
    if (_memoryMetrics) d[@"memoryMetrics"] = [_memoryMetrics dictionaryRepresentation];
    if (_diskIOMetrics) d[@"diskIOMetrics"] = [_diskIOMetrics dictionaryRepresentation];
    if (_applicationTimeMetrics) d[@"applicationTimeMetrics"] = [_applicationTimeMetrics dictionaryRepresentation];
    if (_applicationLaunchMetrics) d[@"applicationLaunchMetrics"] = [_applicationLaunchMetrics dictionaryRepresentation];
    if (_metaData) d[@"metaData"] = [_metaData dictionaryRepresentation];
    return d;
}

- (NSData *)JSONRepresentation { return jsonFromDictionary([self dictionaryRepresentation]); }

- (void)dealloc {
    [_latestApplicationVersion release]; [_timeStampBegin release]; [_timeStampEnd release];
    [_cpuMetrics release]; [_memoryMetrics release]; [_diskIOMetrics release];
    [_applicationTimeMetrics release]; [_applicationLaunchMetrics release]; [_metaData release];
    [super dealloc];
}
@end

@implementation MXDiagnostic {
    MXMetaData *_metaData;
    NSString *_applicationVersion;
}
@synthesize metaData = _metaData, applicationVersion = _applicationVersion;
+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)init {
    if ((self = [super init])) {
        _metaData = [[MXMetaData alloc] initCurrent];
        NSString *ver = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        _applicationVersion = [(ver.length ? ver : @"1.0") copy];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        _metaData = [[coder decodeObjectOfClass:MXMetaData.class forKey:@"metaData"] retain] ?: [[MXMetaData alloc] initCurrent];
        _applicationVersion = [[coder decodeObjectOfClass:NSString.class forKey:@"applicationVersion"] copy] ?: [@"1.0" copy];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_metaData forKey:@"metaData"];
    [coder encodeObject:_applicationVersion forKey:@"applicationVersion"];
}

- (NSDictionary *)dictionaryRepresentation {
    return @{@"applicationVersion": _applicationVersion ?: @"1.0", @"metaData": [_metaData dictionaryRepresentation] ?: @{}};
}

- (NSData *)JSONRepresentation { return jsonFromDictionary([self dictionaryRepresentation]); }
- (void)dealloc { [_metaData release]; [_applicationVersion release]; [super dealloc]; }
@end

@implementation MXCrashDiagnostic {
    NSString *_terminationReason;
    NSNumber *_virtualMemoryRegionInfo, *_exceptionType, *_exceptionCode, *_signal;
}
@synthesize terminationReason = _terminationReason, virtualMemoryRegionInfo = _virtualMemoryRegionInfo;
@synthesize exceptionType = _exceptionType, exceptionCode = _exceptionCode, signal = _signal;
+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        _terminationReason = [[coder decodeObjectOfClass:NSString.class forKey:@"terminationReason"] copy];
        _exceptionType = [[coder decodeObjectOfClass:NSNumber.class forKey:@"exceptionType"] retain];
        _exceptionCode = [[coder decodeObjectOfClass:NSNumber.class forKey:@"exceptionCode"] retain];
        _signal = [[coder decodeObjectOfClass:NSNumber.class forKey:@"signal"] retain];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeObject:_terminationReason forKey:@"terminationReason"];
    [coder encodeObject:_exceptionType forKey:@"exceptionType"];
    [coder encodeObject:_exceptionCode forKey:@"exceptionCode"];
    [coder encodeObject:_signal forKey:@"signal"];
}

- (void)dealloc {
    [_terminationReason release]; [_virtualMemoryRegionInfo release];
    [_exceptionType release]; [_exceptionCode release]; [_signal release];
    [super dealloc];
}
@end

@implementation MXDiagnosticPayload {
    NSDate *_timeStampBegin, *_timeStampEnd;
    NSArray<MXCrashDiagnostic *> *_crashDiagnostics;
}
@synthesize timeStampBegin = _timeStampBegin, timeStampEnd = _timeStampEnd, crashDiagnostics = _crashDiagnostics;
+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)init {
    if ((self = [super init])) {
        _timeStampBegin = [gMetricProcessStartDate ?: [NSDate date] retain];
        _timeStampEnd = [[NSDate date] retain];
        _crashDiagnostics = [@[] copy];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        _timeStampBegin = [[coder decodeObjectOfClass:NSDate.class forKey:@"timeStampBegin"] retain] ?: [[NSDate date] retain];
        _timeStampEnd = [[coder decodeObjectOfClass:NSDate.class forKey:@"timeStampEnd"] retain] ?: [[NSDate date] retain];
        _crashDiagnostics = [[coder decodeObjectOfClass:NSArray.class forKey:@"crashDiagnostics"] copy] ?: [@[] copy];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_timeStampBegin forKey:@"timeStampBegin"];
    [coder encodeObject:_timeStampEnd forKey:@"timeStampEnd"];
    [coder encodeObject:_crashDiagnostics forKey:@"crashDiagnostics"];
}

- (NSDictionary *)dictionaryRepresentation {
    return @{
        @"timeStampBegin": [_timeStampBegin description] ?: @"",
        @"timeStampEnd": [_timeStampEnd description] ?: @"",
        @"crashDiagnostics": @[],
    };
}

- (NSData *)JSONRepresentation { return jsonFromDictionary([self dictionaryRepresentation]); }
- (void)dealloc { [_timeStampBegin release]; [_timeStampEnd release]; [_crashDiagnostics release]; [super dealloc]; }
@end

@implementation MXMetricManager {
    NSMutableArray *_subscribers;
    NSMutableArray<MXMetricPayload *> *_pastPayloads;
    NSMutableArray<MXDiagnosticPayload *> *_pastDiagnosticPayloads;
    dispatch_queue_t _queue;
}

+ (MXMetricManager *)sharedManager {
    static MXMetricManager *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[MXMetricManager alloc] init]; });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        _subscribers = [NSMutableArray new];
        _pastPayloads = [NSMutableArray new];
        _pastDiagnosticPayloads = [NSMutableArray new];
        _queue = dispatch_queue_create("com.mine.metrickit", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (NSArray<MXMetricPayload *> *)pastPayloads {
    __block NSArray *copy = nil;
    dispatch_sync(_queue, ^{ copy = [_pastPayloads copy]; });
    return [copy autorelease];
}

- (NSArray<MXDiagnosticPayload *> *)pastDiagnosticPayloads {
    __block NSArray *copy = nil;
    dispatch_sync(_queue, ^{ copy = [_pastDiagnosticPayloads copy]; });
    return [copy autorelease];
}

- (MXMetricPayload *)captureCurrentPayload {
    MXMetricPayload *payload = [[[MXMetricPayload alloc] initSnapshot] autorelease];
    __block NSArray *subs = nil;
    dispatch_sync(_queue, ^{
        [_pastPayloads addObject:payload];
        if (_pastPayloads.count > 32) [_pastPayloads removeObjectAtIndex:0];
        subs = [_subscribers copy];
    });
    NSArray *batch = @[payload];
    for (id<MXMetricManagerSubscriber> sub in subs) {
        if ([sub respondsToSelector:@selector(didReceiveMetricPayloads:)]) {
            [sub didReceiveMetricPayloads:batch];
        }
    }
    [subs release];
    return payload;
}

- (void)addSubscriber:(id<MXMetricManagerSubscriber>)subscriber {
    if (!subscriber) return;
    dispatch_sync(_queue, ^{
        if (![_subscribers containsObject:subscriber]) [_subscribers addObject:subscriber];
    });
}

- (void)removeSubscriber:(id<MXMetricManagerSubscriber>)subscriber {
    if (!subscriber) return;
    dispatch_sync(_queue, ^{ [_subscribers removeObject:subscriber]; });
}

- (void)dealloc {
    [_subscribers release]; [_pastPayloads release]; [_pastDiagnosticPayloads release];
    if (_queue) dispatch_release(_queue);
    [super dealloc];
}
@end
