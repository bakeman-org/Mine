/* SPDX-License-Identifier: MIT */
#include <stddef.h>
#include <string.h>
mach_msg_return_t mach_msg_send(mach_msg_header_t *message) {
    if (!message)
        return MACH_SEND_INVALID_HEADER;
    return mach_msg(message, MACH_SEND_MSG, message->msgh_size, 0, MACH_PORT_NULL, 0,
                    MACH_PORT_NULL);
}

mach_msg_return_t mach_msg_receive(mach_msg_header_t *message) {
    if (!message)
        return MACH_RCV_INVALID_DATA;
    return mach_msg(message, MACH_RCV_MSG, 0, message->msgh_size, message->msgh_local_port,
                    0, MACH_PORT_NULL);
}

static void destroyMessageDescriptors(mach_msg_header_t *message, mach_port_t task) {
    const uint8_t *const bytes = (const uint8_t *)message;
    const size_t headerSize = sizeof(mach_msg_base_t);
    const size_t typeOffset = offsetof(mach_msg_type_descriptor_t, type);
    if (message->msgh_size < headerSize)
        return;
    mach_msg_body_t body;
    memcpy(&body, bytes + sizeof(*message), sizeof(body));

    // A mixed LP64 descriptor array advances by the concrete layout. Validate
    // the entire array before releasing any body resources.
    for (int release = 0; release < 2; ++release) {
        size_t offset = headerSize;
        for (mach_msg_size_t i = 0; i < body.msgh_descriptor_count; ++i) {
            const size_t remaining = message->msgh_size - offset;
            if (remaining <= typeOffset)
                return;
            uint8_t type = bytes[offset + typeOffset];
            if (type == MACH_MSG_PORT_DESCRIPTOR) {
                mach_msg_port_descriptor_t port;
                if (remaining < sizeof(port))
                    return;
                memcpy(&port, bytes + offset, sizeof(port));
                offset += sizeof(port);
                if (port.disposition != MACH_MSG_TYPE_MOVE_RECEIVE &&
                    port.disposition != MACH_MSG_TYPE_MOVE_SEND &&
                    port.disposition != MACH_MSG_TYPE_MOVE_SEND_ONCE)
                    return;
                if (release && MACH_PORT_VALID(port.name)) {
                    if (port.disposition == MACH_MSG_TYPE_MOVE_RECEIVE)
                        mach_port_mod_refs(task, port.name, MACH_PORT_RIGHT_RECEIVE, -1);
                    else
                        mach_port_deallocate(task, port.name);
                }
            } else if (type == MACH_MSG_OOL_DESCRIPTOR || type == MACH_MSG_OOL_VOLATILE_DESCRIPTOR) {
                mach_msg_ool_descriptor_t memory;
                if (remaining < sizeof(memory))
                    return;
                memcpy(&memory, bytes + offset, sizeof(memory));
                offset += sizeof(memory);
                if (type == MACH_MSG_OOL_DESCRIPTOR && release && memory.deallocate &&
                    memory.address && memory.size)
                    vm_deallocate(task, (vm_address_t)memory.address, memory.size);
            } else {
                return;
            }
        }
    }
}

void mach_msg_destroy(mach_msg_header_t *message) {
    if (!message || message->msgh_size < sizeof(*message))
        return;
    const mach_port_t task = mach_task_self();
    const unsigned replyType = message->msgh_bits & 31;
    if ((replyType == MACH_MSG_TYPE_MOVE_SEND || replyType == MACH_MSG_TYPE_MOVE_SEND_ONCE) &&
        MACH_PORT_VALID(message->msgh_remote_port))
        mach_port_deallocate(task, message->msgh_remote_port);
    if (message->msgh_bits & MACH_MSGH_BITS_COMPLEX)
        destroyMessageDescriptors(message, task);
}
