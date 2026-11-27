/* SPDX-License-Identifier: MIT */
#include <libkern/OSThermalNotification.h>
#include <mine/thermal.h>
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

const char *const kOSThermalNotificationPressureLevelName = "com.apple.system.thermalpressurelevel";

static bool readText(int directory, const char *name, char *output, size_t capacity) {
    int fd = openat(directory, name, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    ssize_t count;
    do { count = read(fd, output, capacity - 1); } while (count < 0 && errno == EINTR);
    close(fd);
    if (count <= 0 || (size_t)count == capacity - 1) return false;
    while (count && isspace((unsigned char)output[count - 1])) --count;
    output[count] = 0;
    return count != 0;
}
static bool readNumber(int directory, const char *name, long long *output) {
    char text[64];
    if (!readText(directory, name, text, sizeof(text))) return false;
    char *end;
    errno = 0;
    long long value = strtoll(text, &end, 10);
    if (errno || end == text || *end) return false;
    *output = value;
    return true;
}
static bool readZone(DIR *zone, uint64_t *pressure) {
    int directory = dirfd(zone);
    char text[64];
    if (readText(directory, "mode", text, sizeof(text)) && !strcmp(text, "disabled")) return false;
    long long current;
    if (!readNumber(directory, "temp", &current)) return false;
    bool available = false;
    for (struct dirent *entry; (entry = readdir(zone));) {
        size_t length = strlen(entry->d_name);
        if (length < 17 || length > NAME_MAX || strncmp(entry->d_name, "trip_point_", 11) ||
            strcmp(entry->d_name + length - 5, "_temp")) continue;
        char type[NAME_MAX + 1];
        memcpy(type, entry->d_name, length - 4);
        memcpy(type + length - 4, "type", 5);
        if (!readText(directory, type, text, sizeof(text))) continue;
        uint64_t trip;
        if (!strcmp(text, "critical")) trip = kOSThermalPressureLevelTrapping;
        else if (!strcmp(text, "hot") || !strcmp(text, "passive")) trip = kOSThermalPressureLevelHeavy;
        else if (!strncmp(text, "active", 6)) trip = kOSThermalPressureLevelModerate;
        else continue;
        long long threshold;
        if (!readNumber(directory, entry->d_name, &threshold)) continue;
        available = true;
        if (current >= threshold && trip > *pressure) *pressure = trip;
    }
    return available;
}
bool mine_read_thermal_pressure(uint64_t *output) {
    if (!output) return false;
    const char *root = getenv("MINE_THERMAL_SYSFS_ROOT");
    DIR *zones = opendir(root && *root ? root : "/sys/class/thermal");
    if (!zones) return false;
    uint64_t pressure = kOSThermalPressureLevelNominal;
    bool available = false;
    for (struct dirent *entry; (entry = readdir(zones));) {
        if (strncmp(entry->d_name, "thermal_zone", 12)) continue;
        int fd = openat(dirfd(zones), entry->d_name, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
        if (fd < 0) continue;
        DIR *zone = fdopendir(fd);
        if (!zone) { close(fd); continue; }
        available |= readZone(zone, &pressure);
        closedir(zone);
    }
    closedir(zones);
    if (available) *output = pressure;
    return available;
}
