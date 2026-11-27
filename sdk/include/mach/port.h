/* SPDX-License-Identifier: MIT */
#ifndef MINE_MACH_PORT_H
#define MINE_MACH_PORT_H
#include "mach_types.h"
#define MACH_MSG_TYPE_COPY_SEND 19U
#define MACH_MSG_TYPE_MAKE_SEND 20U
#define MACH_PORT_NULL ((mach_port_t)0)
#define MACH_PORT_DEAD ((mach_port_t)~0U)
#define MACH_PORT_VALID(name) ((name) != MACH_PORT_NULL && (name) != MACH_PORT_DEAD)
#define MACH_PORT_RIGHT_SEND 0U
#define MACH_PORT_RIGHT_RECEIVE 1U
#define MACH_PORT_RIGHT_SEND_ONCE 2U
#define MACH_PORT_RIGHT_PORT_SET 3U
#define MACH_PORT_RIGHT_DEAD_NAME 4U
#define MACH_PORT_RIGHT_NUMBER 6U
#define MACH_PORT_TYPE(right) ((mach_port_type_t)(1U << ((right) + 16)))
#define MACH_PORT_TYPE_NONE 0U
#define MACH_PORT_TYPE_SEND MACH_PORT_TYPE(MACH_PORT_RIGHT_SEND)
#define MACH_PORT_TYPE_RECEIVE MACH_PORT_TYPE(MACH_PORT_RIGHT_RECEIVE)
#define MACH_PORT_TYPE_SEND_ONCE MACH_PORT_TYPE(MACH_PORT_RIGHT_SEND_ONCE)
#define MACH_PORT_TYPE_PORT_SET MACH_PORT_TYPE(MACH_PORT_RIGHT_PORT_SET)
#define MACH_PORT_TYPE_DEAD_NAME MACH_PORT_TYPE(MACH_PORT_RIGHT_DEAD_NAME)
#define MACH_PORT_TYPE_DNREQUEST ((mach_port_type_t)0x80000000U)

#define MACH_PORT_QLIMIT_DEFAULT 5U
#define MACH_PORT_QLIMIT_MAX 1024U
#define MPO_QLIMIT 0x02U
#define MPO_INSERT_SEND_RIGHT 0x10U
typedef uint64_t mach_port_context_t;
typedef natural_t mach_port_seqno_t;
typedef natural_t mach_port_mscount_t;
typedef struct mach_port_limits {
    natural_t mpl_qlimit;
} mach_port_limits_t;
typedef struct mach_port_options {
    uint32_t flags;
    mach_port_limits_t mpl;
    uint64_t reserved[2];
} mach_port_options_t;
#endif
