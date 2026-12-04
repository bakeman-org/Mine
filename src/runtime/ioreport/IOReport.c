/* SPDX-License-Identifier: MIT */
/* IOReport compatibility image. Apple's private IOReport library exposes the
 * Energy Model counters macmon samples. There is no equivalent kernel service
 * here, so the channel set is synthesised from Linux RAPL counters and served
 * through the same CoreFoundation dictionary shape callers already parse. */
#include <CoreFoundation/CoreFoundation.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

typedef const void *IOReportSubscriptionRef;
typedef CFDictionaryRef IOReportChannelRef;

static const char kValueKey[] = "MineIOReportValue";

static CFStringRef make_string(const char *text) {
    return CFStringCreateWithCString(kCFAllocatorDefault, text ? text : "",
                                     kCFStringEncodingUTF8);
}

static CFStringRef key(const char *name) {
    return make_string(name);
}

static const void *lookup(CFDictionaryRef dict, const char *name) {
    if (!dict) return NULL;
    CFStringRef name_key = key(name);
    const void *value = CFDictionaryGetValue(dict, name_key);
    CFRelease(name_key);
    return value;
}

static void set_string(CFMutableDictionaryRef dict, const char *name, const char *text) {
    CFStringRef name_key = key(name), value = make_string(text);
    CFDictionarySetValue(dict, name_key, value);
    CFRelease(value);
    CFRelease(name_key);
}

static void set_number(CFMutableDictionaryRef dict, const char *name, int64_t number) {
    CFStringRef name_key = key(name);
    CFNumberRef value = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &number);
    if (value) {
        CFDictionarySetValue(dict, name_key, value);
        CFRelease(value);
    }
    CFRelease(name_key);
}

static int64_t number_value(CFDictionaryRef dict, const char *name) {
    CFNumberRef value = (CFNumberRef)lookup(dict, name);
    int64_t number = 0;
    if (value && CFNumberGetValue(value, kCFNumberSInt64Type, &number)) return number;
    return 0;
}

static const char *text_value(CFDictionaryRef dict, const char *name, char *buffer, size_t size) {
    CFStringRef value = (CFStringRef)lookup(dict, name);
    if (!value || !CFStringGetCString(value, buffer, (CFIndex)size, kCFStringEncodingUTF8))
        buffer[0] = 0;
    return buffer;
}

enum { ChannelCPU, ChannelGPU, ChannelANE, ChannelDRAM, ChannelCount };
static const char *const channel_names[ChannelCount] = {"CPU Energy", "GPU Energy", "ANE", "DRAM"};

static uint64_t read_counter(const char *path) {
    char data[64];
    int fd = open(path, O_RDONLY);
    if (fd < 0) return 0;
    ssize_t count = read(fd, data, sizeof(data) - 1);
    close(fd);
    if (count <= 0) return 0;
    data[count] = 0;
    uint64_t value = 0;
    for (ssize_t i = 0; i < count && data[i] >= '0' && data[i] <= '9'; ++i)
        value = value * 10 + (uint64_t)(data[i] - '0');
    return value;
}

/* Returns the accumulated energy in microjoules for one logical channel. */
static uint64_t energy_counter(int channel) {
    if (channel == ChannelCPU) {
        uint64_t total = 0;
        for (int domain = 0; domain < 8; ++domain) {
            char path[96];
            snprintf(path, sizeof(path), "/sys/class/powercap/intel-rapl:%d/energy_uj", domain);
            uint64_t value = read_counter(path);
            if (value) total += value;
        }
        return total;
    }
    if (channel == ChannelDRAM) {
        uint64_t total = 0;
        for (int domain = 0; domain < 8; ++domain) {
            for (int sub = 0; sub < 4; ++sub) {
                char path[112];
                snprintf(path, sizeof(path), "/sys/class/powercap/intel-rapl:%d:%d/name", domain, sub);
                char name[64];
                int fd = open(path, O_RDONLY);
                if (fd < 0) continue;
                ssize_t count = read(fd, name, sizeof(name) - 1);
                close(fd);
                if (count <= 0) continue;
                name[count] = 0;
                if (!strstr(name, "dram")) continue;
                snprintf(path, sizeof(path), "/sys/class/powercap/intel-rapl:%d:%d/energy_uj",
                         domain, sub);
                total += read_counter(path);
            }
        }
        return total;
    }
    return 0;
}

static CFMutableDictionaryRef channel_descriptor(int channel) {
    CFMutableDictionaryRef item = CFDictionaryCreateMutable(
        kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    if (!item) return NULL;
    set_string(item, "IOReportGroupName", "Energy Model");
    set_string(item, "IOReportSubGroupName", "");
    set_string(item, "IOReportChannelName", channel_names[channel]);
    set_string(item, "IOReportChannelUnit", "uJ");
    set_number(item, "IOReportChannelID", channel);
    set_number(item, "IOReportDriverID", 0);
    return item;
}

static CFMutableDictionaryRef channels_dictionary(void) {
    CFMutableDictionaryRef dictionary = CFDictionaryCreateMutable(
        kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFMutableArrayRef array = CFArrayCreateMutable(kCFAllocatorDefault, ChannelCount,
                                                   &kCFTypeArrayCallBacks);
    if (!dictionary || !array) {
        if (dictionary) CFRelease(dictionary);
        if (array) CFRelease(array);
        return NULL;
    }
    for (int channel = 0; channel < ChannelCount; ++channel) {
        CFMutableDictionaryRef item = channel_descriptor(channel);
        if (!item) continue;
        CFArrayAppendValue(array, item);
        CFRelease(item);
    }
    CFStringRef name = key("IOReportChannels");
    CFDictionarySetValue(dictionary, name, array);
    CFRelease(name);
    CFRelease(array);
    return dictionary;
}

static CFDictionaryRef sample_for(CFDictionaryRef descriptor, int64_t value) {
    CFMutableDictionaryRef sample = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, descriptor);
    if (!sample) return NULL;
    set_number(sample, kValueKey, value);
    return sample;
}

CFDictionaryRef IOReportCopyAllChannels(uint64_t options, uint64_t extra) {
    (void)options;
    (void)extra;
    return channels_dictionary();
}

IOReportSubscriptionRef IOReportCreateSubscription(const void *allocator, CFMutableDictionaryRef channels,
                                                   CFMutableDictionaryRef *subscribed, uint64_t flags,
                                                   const void *context) {
    (void)allocator;
    (void)flags;
    (void)context;
    if (!channels) return NULL;
    if (subscribed) {
        *subscribed = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, channels);
        if (!*subscribed) return NULL;
    }
    return (IOReportSubscriptionRef)CFRetain(channels);
}

CFDictionaryRef IOReportCreateSamples(IOReportSubscriptionRef subscription, CFMutableDictionaryRef channels,
                                      const void *context) {
    (void)subscription;
    (void)context;
    if (!channels) return NULL;
    const void *items = lookup(channels, "IOReportChannels");
    if (!items) return NULL;
    CFArrayRef array = (CFArrayRef)items;
    CFIndex count = CFArrayGetCount(array);
    CFMutableDictionaryRef samples = CFDictionaryCreateMutable(
        kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFMutableArrayRef sample_array = CFArrayCreateMutable(kCFAllocatorDefault, count,
                                                          &kCFTypeArrayCallBacks);
    if (!samples || !sample_array) {
        if (samples) CFRelease(samples);
        if (sample_array) CFRelease(sample_array);
        return NULL;
    }
    for (CFIndex index = 0; index < count; ++index) {
        CFDictionaryRef descriptor = (CFDictionaryRef)CFArrayGetValueAtIndex(array, index);
        char name[64];
        int64_t value = 0;
        text_value(descriptor, "IOReportChannelName", name, sizeof(name));
        for (int channel = 0; channel < ChannelCount; ++channel) {
            if (strcmp(name, channel_names[channel]) == 0) {
                value = (int64_t)energy_counter(channel);
                break;
            }
        }
        CFDictionaryRef sample = sample_for(descriptor, value);
        if (!sample) continue;
        CFArrayAppendValue(sample_array, sample);
        CFRelease(sample);
    }
    CFStringRef name = key("IOReportChannels");
    CFDictionarySetValue(samples, name, sample_array);
    CFRelease(name);
    CFRelease(sample_array);
    return samples;
}

CFDictionaryRef IOReportCreateSamplesDelta(CFDictionaryRef previous, CFDictionaryRef current,
                                           const void *context) {
    (void)context;
    if (!current) return NULL;
    const void *current_items = lookup(current, "IOReportChannels");
    if (!current_items) return NULL;
    const void *previous_items = lookup(previous, "IOReportChannels");
    CFArrayRef current_array = (CFArrayRef)current_items;
    CFArrayRef previous_array = (CFArrayRef)previous_items;
    CFIndex previous_count = previous_array ? CFArrayGetCount(previous_array) : 0;
    CFIndex count = CFArrayGetCount(current_array);
    CFMutableDictionaryRef result = CFDictionaryCreateMutable(
        kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFMutableArrayRef delta_array = CFArrayCreateMutable(kCFAllocatorDefault, count,
                                                         &kCFTypeArrayCallBacks);
    if (!result || !delta_array) {
        if (result) CFRelease(result);
        if (delta_array) CFRelease(delta_array);
        return NULL;
    }
    for (CFIndex index = 0; index < count; ++index) {
        CFDictionaryRef sample = (CFDictionaryRef)CFArrayGetValueAtIndex(current_array, index);
        char name[64];
        text_value(sample, "IOReportChannelName", name, sizeof(name));
        int64_t delta = number_value(sample, kValueKey);
        for (CFIndex other = 0; other < previous_count; ++other) {
            CFDictionaryRef earlier = (CFDictionaryRef)CFArrayGetValueAtIndex(previous_array, other);
            char earlier_name[64];
            text_value(earlier, "IOReportChannelName", earlier_name, sizeof(earlier_name));
            if (strcmp(name, earlier_name) == 0) {
                delta -= number_value(earlier, kValueKey);
                break;
            }
        }
        CFDictionaryRef item = sample_for(sample, delta);
        if (!item) continue;
        CFArrayAppendValue(delta_array, item);
        CFRelease(item);
    }
    CFStringRef name_key = key("IOReportChannels");
    CFDictionarySetValue(result, name_key, delta_array);
    CFRelease(name_key);
    CFRelease(delta_array);
    return result;
}

CFStringRef IOReportChannelGetGroup(IOReportChannelRef channel) {
    return (CFStringRef)lookup(channel, "IOReportGroupName");
}

CFStringRef IOReportChannelGetSubGroup(IOReportChannelRef channel) {
    return (CFStringRef)lookup(channel, "IOReportSubGroupName");
}

CFStringRef IOReportChannelGetChannelName(IOReportChannelRef channel) {
    return (CFStringRef)lookup(channel, "IOReportChannelName");
}

CFStringRef IOReportChannelGetDriverID(IOReportChannelRef channel) {
    return (CFStringRef)lookup(channel, "IOReportDriverID");
}

uint64_t IOReportChannelGetChannelID(IOReportChannelRef channel) {
    return (uint64_t)number_value(channel, "IOReportChannelID");
}

CFStringRef IOReportChannelGetUnitLabel(IOReportChannelRef channel) {
    return (CFStringRef)lookup(channel, "IOReportChannelUnit");
}

int64_t IOReportSimpleGetIntegerValue(IOReportChannelRef channel, int32_t index) {
    (void)index;
    return number_value(channel, kValueKey);
}

int32_t IOReportStateGetCount(IOReportChannelRef channel) {
    (void)channel;
    return 0;
}

CFStringRef IOReportStateGetNameForIndex(IOReportChannelRef channel, int32_t index) {
    (void)channel;
    (void)index;
    return NULL;
}

int64_t IOReportStateGetResidency(IOReportChannelRef channel, int32_t index) {
    (void)channel;
    (void)index;
    return 0;
}
