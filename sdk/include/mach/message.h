/* SPDX-License-Identifier: MIT -- 64-bit Darwin Mach messages. */
#pragma once
#include "port.h"
typedef uint32_t mach_msg_size_t, mach_msg_bits_t, mach_msg_timeout_t;
typedef uint32_t mach_msg_type_name_t;
typedef unsigned int mach_msg_descriptor_type_t, mach_msg_copy_options_t;
typedef int32_t mach_msg_return_t, mach_msg_option_t, mach_msg_id_t;
typedef uint32_t mach_msg_trailer_type_t;
typedef integer_t *mach_msg_trailer_info_t;
typedef struct {
    mach_msg_bits_t msgh_bits;
    mach_msg_size_t msgh_size;
    mach_port_t msgh_remote_port, msgh_local_port, msgh_voucher_port;
    mach_msg_id_t msgh_id;
} mach_msg_header_t;
typedef struct {
    uint32_t msgh_trailer_type, msgh_trailer_size;
} mach_msg_trailer_t;
/* Opaque Darwin task/sender identity; interpret with bsm/libbsm.h. */
typedef struct { unsigned int val[8]; } audit_token_t;
typedef struct {
    uint32_t msgh_trailer_type, msgh_trailer_size, msgh_seqno;
    uint32_t msgh_sender[2];
    audit_token_t msgh_audit;
} mach_msg_audit_trailer_t;
#define MACH_RCV_TRAILER_TYPE(v) ((unsigned)(v) << 28)
#define MACH_RCV_TRAILER_ELEMENTS(v) ((unsigned)(v) << 24)
#define MACH_RCV_TRAILER_NULL 0
#define MACH_RCV_TRAILER_SEQNO 1
#define MACH_RCV_TRAILER_SENDER 2
#define MACH_RCV_TRAILER_AUDIT 3

#define MACH_MSGH_BITS(remote, local) ((remote) | ((local) << 8))
#define MACH_MSGH_BITS_COMPLEX 0x80000000U
#define MACH_MSG_PORT_DESCRIPTOR 0U
#define MACH_MSG_OOL_DESCRIPTOR 1U
#define MACH_MSG_OOL_PORTS_DESCRIPTOR 2U
#define MACH_MSG_OOL_VOLATILE_DESCRIPTOR 3U
#define MACH_MSG_PHYSICAL_COPY 0U
#define MACH_MSG_VIRTUAL_COPY 1U
#define MACH_MSG_TYPE_MOVE_RECEIVE 16
typedef struct {
    mach_msg_size_t msgh_descriptor_count;
} mach_msg_body_t;
typedef struct {
    mach_port_t name;
    uint32_t pad1;
    uint16_t pad2;
    uint8_t disposition;
    uint8_t type;
} mach_msg_port_descriptor_t;
#pragma pack(push, 4)
typedef struct {
    void *address;
    uint8_t deallocate, copy, pad1, type;
    mach_msg_size_t size;
} mach_msg_ool_descriptor_t;
typedef struct {
    void *address;
    uint8_t deallocate, copy, disposition, type;
    mach_msg_size_t count;
} mach_msg_ool_ports_descriptor_t;
typedef struct {
    uint32_t pad1, pad2;
    uint8_t pad3[3], type;
} mach_msg_type_descriptor_t;
typedef union {
    mach_msg_port_descriptor_t port;
    mach_msg_ool_descriptor_t out_of_line;
    mach_msg_ool_ports_descriptor_t ool_ports;
    mach_msg_type_descriptor_t type;
} mach_msg_descriptor_t;
typedef struct {
    mach_msg_header_t header;
    mach_msg_body_t body;
} mach_msg_base_t;
#pragma pack(pop)
#define MACH_MSG_TYPE_MOVE_SEND 17
#define MACH_MSG_TYPE_MOVE_SEND_ONCE 18
#define MACH_MSG_TYPE_MAKE_SEND_ONCE 21
#define MACH_MSG_SUCCESS 0
#define MACH_SEND_MSG 1
#define MACH_RCV_MSG 2
#define MACH_RCV_LARGE 4
#define MACH_SEND_TIMEOUT 16
#define MACH_RCV_TIMEOUT 256
#define MACH_RCV_INTERRUPT 1024
#define MACH_SEND_INVALID_DEST 0x10000003
#define MACH_SEND_TIMED_OUT 0x10000004
#define MACH_SEND_MSG_TOO_SMALL 0x10000008
#define MACH_SEND_INVALID_REPLY 0x10000009
#define MACH_SEND_INVALID_RIGHT 0x1000000a
#define MACH_SEND_INVALID_MEMORY 0x1000000c
#define MACH_SEND_NO_BUFFER 0x1000000d
#define MACH_SEND_TOO_LARGE 0x1000000e
#define MACH_SEND_INVALID_TYPE 0x1000000f
#define MACH_SEND_INVALID_HEADER 0x10000010
#define MACH_SEND_INVALID_OPTIONS 0x10000013
#define MACH_RCV_INVALID_NAME 0x10004002
#define MACH_RCV_TIMED_OUT 0x10004003
#define MACH_RCV_TOO_LARGE 0x10004004
#define MACH_RCV_INTERRUPTED 0x10004005
#define MACH_RCV_INVALID_DATA 0x10004008
#define MACH_RCV_PORT_DIED 0x10004009
#define MACH_RCV_BODY_ERROR 0x1000400c
#define MACH_MSG_IPC_SPACE 0x00002000
#define MACH_MSG_VM_SPACE 0x00001000
#define MACH_MSG_VM_KERNEL 0x00000400
#ifdef __cplusplus
extern "C" {
#endif
mach_msg_return_t mach_msg(mach_msg_header_t *, mach_msg_option_t, mach_msg_size_t, mach_msg_size_t,
                           mach_port_t, mach_msg_timeout_t, mach_port_t);
mach_msg_return_t mach_msg_send(mach_msg_header_t *);
mach_msg_return_t mach_msg_receive(mach_msg_header_t *);
void mach_msg_destroy(mach_msg_header_t *);
#ifdef __cplusplus
}
#endif
