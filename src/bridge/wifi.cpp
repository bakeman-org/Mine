// SPDX-License-Identifier: MIT -- Linux nl80211 read-only Wi-Fi state.
#include "../../sdk/include/mine/wifi_abi.h"

#include <algorithm>
#include <chrono>
#include <cstring>
#include <linux/genetlink.h>
#include <linux/nl80211.h>
#include <mutex>
#include <net/if.h>
#include <new>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>
#include <vector>

namespace {
static_assert(sizeof(mine_wifi_interface) == 44 && IFNAMSIZ == 16);

struct Attributes {
    const unsigned char *bytes;
    size_t size;

    Attributes get(unsigned type) const {
        const auto *pos = bytes;
        size_t left = size;
        while (left >= sizeof(nlattr)) {
            nlattr header;
            std::memcpy(&header, pos, sizeof(header));
            if (header.nla_len < NLA_HDRLEN || header.nla_len > left)
                break;
            if ((header.nla_type & NLA_TYPE_MASK) == type)
                return {pos + NLA_HDRLEN, header.nla_len - size_t(NLA_HDRLEN)};
            size_t step = NLA_ALIGN(header.nla_len);
            if (step > left)
                break;
            pos += step;
            left -= step;
        }
        return {};
    }

    template <class T> T value() const {
        T result{};
        if (size >= sizeof(T))
            std::memcpy(&result, bytes, sizeof(result));
        return result;
    }
};

struct Socket {
    int fd;
    ~Socket() { if (fd >= 0) close(fd); }
};

class WiFiNetlink {
    Socket socket_{socket(AF_NETLINK, SOCK_RAW | SOCK_CLOEXEC, NETLINK_GENERIC)};
    uint32_t sequence_ = 0;
    uint16_t family_ = 0;

    template <class Read>
    bool query(uint16_t family, uint8_t command, bool dump, uint16_t type,
               const void *value, size_t length, Read read) {
        struct {
            nlmsghdr header;
            genlmsghdr generic;
            nlattr attribute;
            unsigned char value[16];
        } request{};
        const uint32_t seq = ++sequence_;
        request.header.nlmsg_len = NLMSG_HDRLEN + GENL_HDRLEN;
        request.header.nlmsg_type = family;
        request.header.nlmsg_flags = NLM_F_REQUEST | (dump ? NLM_F_DUMP : 0);
        request.header.nlmsg_seq = seq;
        request.generic.cmd = command;
        request.generic.version = 1;
        if (length) {
            request.attribute.nla_type = type;
            request.attribute.nla_len = NLA_HDRLEN + length;
            std::memcpy(request.value, value, length);
            request.header.nlmsg_len += NLA_ALIGN(request.attribute.nla_len);
        }

        sockaddr_nl address{};
        address.nl_family = AF_NETLINK;
        if (sendto(socket_.fd, &request, request.header.nlmsg_len, 0,
                   reinterpret_cast<sockaddr *>(&address), sizeof(address)) < 0)
            return false;

        alignas(nlmsghdr) unsigned char buffer[32768];
        for (int packets = 0; packets < 32; ++packets) {
            socklen_t addressSize = sizeof(address);
            auto length = recvfrom(socket_.fd, buffer, sizeof(buffer), MSG_TRUNC,
                                   reinterpret_cast<sockaddr *>(&address), &addressSize);
            if (length <= 0 || size_t(length) > sizeof(buffer) || addressSize != sizeof(address) ||
                address.nl_family != AF_NETLINK || address.nl_pid != 0)
                return false;
            int remaining = int(length);
            for (auto *msg = reinterpret_cast<const nlmsghdr *>(buffer);
                 NLMSG_OK(msg, remaining); msg = NLMSG_NEXT(msg, remaining)) {
                if (msg->nlmsg_seq != seq)
                    continue;
                if (msg->nlmsg_flags & NLM_F_DUMP_INTR)
                    return false;
                if (msg->nlmsg_type == NLMSG_DONE) {
                    int error = Attributes{static_cast<const unsigned char *>(NLMSG_DATA(msg)),
                                           msg->nlmsg_len - size_t(NLMSG_HDRLEN)}.value<int>();
                    return error == 0;
                }
                if (msg->nlmsg_type == NLMSG_ERROR)
                    return false;
                constexpr size_t headerSize = NLMSG_HDRLEN + GENL_HDRLEN;
                if (msg->nlmsg_type != family || msg->nlmsg_len < headerSize)
                    continue;
                read(Attributes{reinterpret_cast<const unsigned char *>(msg) + headerSize,
                                msg->nlmsg_len - headerSize});
                if (!dump)
                    return true;
            }
        }
        return false;
    }

public:
    WiFiNetlink() {
        if (socket_.fd < 0)
            return;
        timeval timeout{0, 100000};
        if (setsockopt(socket_.fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout)) < 0)
            return;
        constexpr char name[] = "nl80211";
        query(GENL_ID_CTRL, CTRL_CMD_GETFAMILY, false, CTRL_ATTR_FAMILY_NAME, name, sizeof(name),
              [&](Attributes attrs) { family_ = attrs.get(CTRL_ATTR_FAMILY_ID).value<uint16_t>(); });
    }

    template <class Read> bool dump(uint8_t command, uint32_t ifindex, Read read) {
        return family_ && query(family_, command, true, NL80211_ATTR_IFINDEX, &ifindex,
                                ifindex ? sizeof(ifindex) : 0, read);
    }
};

struct Interface {
    uint32_t index;
    mine_wifi_interface state;
};

uint32_t interfaceMode(uint32_t type) {
    switch (type) {
        case NL80211_IFTYPE_STATION: return MINE_WIFI_MODE_STATION;
        case NL80211_IFTYPE_ADHOC: return MINE_WIFI_MODE_IBSS;
        case NL80211_IFTYPE_AP: return MINE_WIFI_MODE_AP;
        default: return MINE_WIFI_MODE_NONE;
    }
}

uint32_t phyMode(Attributes rate) {
    if (rate.get(NL80211_RATE_INFO_EHT_MCS).bytes)
        return MINE_WIFI_PHY_11BE;
    if (rate.get(NL80211_RATE_INFO_HE_MCS).bytes)
        return MINE_WIFI_PHY_11AX;
    if (rate.get(NL80211_RATE_INFO_VHT_MCS).bytes)
        return MINE_WIFI_PHY_11AC;
    if (rate.get(NL80211_RATE_INFO_MCS).bytes)
        return MINE_WIFI_PHY_11N;
    return MINE_WIFI_PHY_NONE;
}

void stationState(WiFiNetlink &wifi, Interface &interface) {
    auto state = interface.state;
    if (wifi.dump(NL80211_CMD_GET_STATION, interface.index, [&](Attributes attrs) {
        auto station = attrs.get(NL80211_ATTR_STA_INFO);
        if (!station.bytes || (state.flags & MINE_WIFI_ASSOCIATED))
            return;
        auto rate = station.get(NL80211_STA_INFO_TX_BITRATE);
        state.flags |= MINE_WIFI_ASSOCIATED;
        state.signal_dbm = station.get(NL80211_STA_INFO_SIGNAL).value<int8_t>();
        state.transmit_100kbps = rate.get(NL80211_RATE_INFO_BITRATE32).value<uint32_t>();
        if (!state.transmit_100kbps)
            state.transmit_100kbps = rate.get(NL80211_RATE_INFO_BITRATE).value<uint16_t>();
        state.phy = phyMode(rate);
    }))
        interface.state = state;
}

void noiseState(WiFiNetlink &wifi, Interface &interface) {
    int32_t noise = 0;
    if (wifi.dump(NL80211_CMD_GET_SURVEY, interface.index, [&](Attributes attrs) {
        auto survey = attrs.get(NL80211_ATTR_SURVEY_INFO);
        if (survey.get(NL80211_SURVEY_INFO_IN_USE).bytes &&
            survey.get(NL80211_SURVEY_INFO_FREQUENCY).value<uint32_t>() == interface.state.frequency_mhz)
            noise = survey.get(NL80211_SURVEY_INFO_NOISE).value<int8_t>();
    }))
        interface.state.noise_dbm = noise;
}

std::vector<Interface> readInterfaces() {
    WiFiNetlink wifi;
    std::vector<Interface> interfaces;
    if (!wifi.dump(NL80211_CMD_GET_INTERFACE, 0, [&](Attributes attrs) {
        auto index = attrs.get(NL80211_ATTR_IFINDEX).value<uint32_t>();
        auto name = attrs.get(NL80211_ATTR_IFNAME);
        if (!index || name.size < 2 || name.size > IFNAMSIZ || name.bytes[name.size - 1])
            return;
        Interface item{index, {}};
        std::memcpy(item.state.name, name.bytes, name.size);
        item.state.mode = interfaceMode(attrs.get(NL80211_ATTR_IFTYPE).value<uint32_t>());
        item.state.frequency_mhz = attrs.get(NL80211_ATTR_WIPHY_FREQ).value<uint32_t>();
        interfaces.push_back(item);
    }))
        return {};

    Socket flags{socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0)};
    for (auto &item : interfaces) {
        ifreq request{};
        std::memcpy(request.ifr_name, item.state.name, sizeof(request.ifr_name));
        if (flags.fd >= 0 && ioctl(flags.fd, SIOCGIFFLAGS, &request) == 0 && (request.ifr_flags & IFF_UP))
            item.state.flags |= MINE_WIFI_POWERED;
        else {
            item.state.mode = MINE_WIFI_MODE_NONE;
            item.state.frequency_mhz = 0;
        }
        if (item.state.mode == MINE_WIFI_MODE_STATION)
            stationState(wifi, item);
        if (item.state.flags & MINE_WIFI_ASSOCIATED)
            noiseState(wifi, item);
    }
    std::sort(interfaces.begin(), interfaces.end(), [](const Interface &a, const Interface &b) {
        if (a.state.flags != b.state.flags)
            return a.state.flags > b.state.flags;
        return a.index < b.index;
    });
    return interfaces;
}
} // namespace

extern "C" size_t mine_host_wifi_interfaces(const char *name, mine_wifi_interface *out,
                                            size_t capacity) {
    using Clock = std::chrono::steady_clock;
    static std::mutex mutex;
    static std::vector<Interface> interfaces;
    static Clock::time_point expires;
    try {
        std::lock_guard lock(mutex);
        if (Clock::now() >= expires) {
            interfaces = readInterfaces();
            expires = Clock::now() + std::chrono::milliseconds(250);
        }
        size_t count = 0;
        for (const auto &item : interfaces) {
            if (name && std::strcmp(name, item.state.name))
                continue;
            if (out) {
                if (count == capacity)
                    break;
                out[count] = item.state;
            }
            ++count;
        }
        return count;
    } catch (const std::bad_alloc &) {
        return 0;
    }
}
