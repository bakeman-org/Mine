/* SPDX-License-Identifier: MIT -- configured against Mine guest SDK APIs. */
#pragma once
#if defined(__aarch64__)
#define CURL_OS "arm64-apple-darwin Mine"
#else
#define CURL_OS "x86_64-apple-darwin Mine"
#endif
#define SIZEOF_CURL_OFF_T 8
#define SIZEOF_LONG 8
#define SIZEOF_SIZE_T 8
#define SIZEOF_OFF_T 8
#define SIZEOF_TIME_T 8
#define SIZEOF_CURL_SOCKET_T 4
#define RECV_TYPE_ARG1 int
#define RECV_TYPE_ARG2 void *
#define RECV_TYPE_ARG3 size_t
#define RECV_TYPE_ARG4 int
#define RECV_TYPE_RETV ssize_t
#define SEND_TYPE_ARG1 int
#define SEND_TYPE_ARG2 void *
#define SEND_TYPE_ARG3 size_t
#define SEND_TYPE_ARG4 int
#define SEND_TYPE_RETV ssize_t
#define CURL_CA_BUNDLE "/etc/ssl/certs/ca-certificates.crt"
#define HAVE_ARPA_INET_H 1
#define HAVE_ATOMIC 1
#define HAVE_STDBOOL_H 1
#define HAVE_BOOL_T 1
#define HAVE_STDINT_H 1
#define HAVE_INTTYPES_H 1
#define HAVE_STDLIB_H 1
#define HAVE_STRING_H 1
#define HAVE_STRINGS_H 1
#define HAVE_SYS_TYPES_H 1
#define HAVE_SYS_STAT_H 1
#define HAVE_SYS_SOCKET_H 1
#define HAVE_SYS_TIME_H 1
#define HAVE_SYS_SELECT_H 1
#define HAVE_UNISTD_H 1
#define HAVE_FCNTL_H 1
#define HAVE_FCNTL 1
#define HAVE_FCNTL_O_NONBLOCK 1
#define HAVE_NETINET_IN_H 1
#define HAVE_NETINET_TCP_H 1
#define HAVE_NETDB_H 1
#define HAVE_POLL_H 1
#define HAVE_POLL 1
#define HAVE_GETADDRINFO 1
#define HAVE_FREEADDRINFO 1
#define HAVE_GETSOCKNAME 1
#define HAVE_GETPEERNAME 1
#define HAVE_GETHOSTNAME 1
#define HAVE_GETEUID 1
#define HAVE_GETPPID 1
#define HAVE_GETTIMEOFDAY 1
#define HAVE_GMTIME_R 1
#define HAVE_LOCALTIME_R 1
#define HAVE_CLOCK_GETTIME_MONOTONIC 1
#define HAVE_FSEEKO 1
#define HAVE_DECL_FSEEKO 1
#define HAVE_FTRUNCATE 1
#define HAVE_SNPRINTF 1
#define HAVE_STRDUP 1
#define HAVE_STRTOLL 1
#define HAVE_SIGNAL 1
#define HAVE_SIGACTION 1
#define HAVE_STRUCT_TIMEVAL 1
#define HAVE_SOCKADDR_IN6_SIN6_SCOPE_ID 1
#define HAVE_SOCKET 1
#define HAVE_RECV 1
#define HAVE_SEND 1
#define HAVE_SA_FAMILY_T 1
#define USE_IPV6 1
#define USE_MBEDTLS 1
#define HAVE_THREADS_POSIX 1
#define HAVE_PTHREAD_H 1
#define CURL_DISABLE_DICT 1
#define CURL_DISABLE_FILE 1
#define CURL_DISABLE_FTP 1
#define CURL_DISABLE_GOPHER 1
#define CURL_DISABLE_IMAP 1
#define CURL_DISABLE_IPFS 1
#define CURL_DISABLE_LDAP 1
#define CURL_DISABLE_LDAPS 1
#define CURL_DISABLE_MQTT 1
#define CURL_DISABLE_POP3 1
#define CURL_DISABLE_RTSP 1
#define CURL_DISABLE_SMB 1
#define CURL_DISABLE_SMTP 1
#define CURL_DISABLE_TELNET 1
#define CURL_DISABLE_TFTP 1
#define CURL_DISABLE_WEBSOCKETS 1
#define CURL_DISABLE_SOCKETPAIR 1
#define CURL_DISABLE_UNIX_SOCKETS 1

/* fd_set is public curl ABI even when the actual I/O pump uses poll(). */
#include <sys/select.h>
#define CURL_HIDDEN_SYMBOLS 1
#define CURL_EXTERN_SYMBOL __attribute__((visibility("default")))
#define MINE_GUEST_POSIX_TRANSPORT 1
