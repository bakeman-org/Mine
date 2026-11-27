/* SPDX-License-Identifier: MIT */
#pragma once
#import <xpc/xpc.h>

enum MineXPCPacketType { MineXPCEvent, MineXPCRequest, MineXPCReply };
typedef struct {
    unsigned char *data;
    uint32_t size;
} MineXPCPacket;

__attribute__((visibility("hidden")))
MineXPCPacket mine_xpc_encode(xpc_object_t);
__attribute__((visibility("hidden")))
void mine_xpc_packet_route(MineXPCPacket, enum MineXPCPacketType, uint64_t);
__attribute__((visibility("hidden")))
xpc_object_t mine_xpc_decode(const void *, size_t, enum MineXPCPacketType *, uint64_t *);
