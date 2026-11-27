/* SPDX-License-Identifier: MIT -- shared Darwin error text for both guest ISAs. */
#include <mach/mach_error.h>

char *mach_error_string(kern_return_t error) {
    switch (error) {
    case KERN_SUCCESS: return "success";
    case KERN_INVALID_ADDRESS: return "invalid address";
    case KERN_PROTECTION_FAILURE: return "protection failure";
    case KERN_NO_SPACE: return "no space available";
    case KERN_INVALID_ARGUMENT: return "invalid argument";
    case KERN_FAILURE: return "failure";
    case KERN_RESOURCE_SHORTAGE: return "resource shortage";
    case KERN_ALREADY_IN_SET: return "port is already in the set";
    case KERN_NOT_IN_SET: return "port is not in the set";
    case KERN_ABORTED: return "aborted";
    case KERN_INVALID_NAME: return "invalid name";
    case KERN_INVALID_TASK: return "invalid task";
    case KERN_INVALID_RIGHT: return "invalid right";
    case KERN_INVALID_VALUE: return "invalid value";
    case KERN_UREFS_OVERFLOW: return "port user reference overflow";
    case KERN_RIGHT_EXISTS: return "right already exists";
    case KERN_INVALID_HOST: return "invalid host";
    case KERN_TERMINATED: return "terminated";
    case KERN_NOT_SUPPORTED: return "operation not supported";
    case KERN_OPERATION_TIMED_OUT: return "operation timed out";
    case MACH_SEND_INVALID_DEST: return "invalid destination port";
    case MACH_SEND_TIMED_OUT: return "send timed out";
    case MACH_SEND_MSG_TOO_SMALL: return "send message too small";
    case MACH_SEND_INVALID_REPLY: return "invalid reply port";
    case MACH_SEND_INVALID_RIGHT: return "invalid send right";
    case MACH_SEND_INVALID_MEMORY: return "invalid send memory";
    case MACH_SEND_NO_BUFFER: return "no send buffer available";
    case MACH_SEND_INVALID_HEADER: return "invalid message header";
    case MACH_SEND_INVALID_OPTIONS: return "invalid message options";
    case MACH_RCV_INVALID_NAME: return "invalid receive port";
    case MACH_RCV_TIMED_OUT: return "receive timed out";
    case MACH_RCV_TOO_LARGE: return "receive message too large";
    case MACH_RCV_INTERRUPTED: return "receive interrupted";
    case MACH_RCV_INVALID_DATA: return "invalid receive buffer";
    case MACH_RCV_PORT_DIED: return "receive port destroyed";
    default: return "unknown Mach error";
    }
}
