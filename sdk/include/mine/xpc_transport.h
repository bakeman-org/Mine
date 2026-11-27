/* SPDX-License-Identifier: MIT -- private Mine-to-Mine transport, not Apple XPC wire. */
#pragma once
#include <stdint.h>
#define MINE_XPC_MAX_FRAME (16u*1024u*1024u)
struct mine_xpc_endpoint { uint32_t length; unsigned char address[104]; };
int mine_xpc_listen(struct mine_xpc_endpoint *);
int mine_xpc_connect(const struct mine_xpc_endpoint *);
int mine_xpc_peer_pid(int,int32_t *);
int mine_xpc_accept(int,int32_t *);
int mine_xpc_send(int,const void *,uint32_t);
/* 1=complete owned frame (free with free), 0=clean EOF, -1=error/truncated frame. */
int mine_xpc_receive(int,void **,uint32_t *);

struct mine_xpc_identity { int32_t pid;uint32_t uid,gid; };
int mine_xpc_peer_identity(int,struct mine_xpc_identity *);

int mine_xpc_listen_at(const struct mine_xpc_endpoint *);

/* A published name lives until its returned descriptor is closed. */
int mine_xpc_publish(const char *, const struct mine_xpc_endpoint *);
int mine_xpc_resolve(const char *, struct mine_xpc_endpoint *);
