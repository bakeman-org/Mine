// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
#include <string>

struct attrlist;
namespace mine {
// These are Darwin's LP64 layouts, including the 32-bit timeval microseconds.
// Do not use the native Linux timeval here.
struct CatalogSearchTimeval { int64_t seconds; int32_t microseconds, padding; };
struct CatalogSearchBlock {
    const attrlist *returnattrs;
    void *returnbuffer;
    size_t returnbuffersize;
    uint64_t maxmatches;
    CatalogSearchTimeval timelimit;
    const void *searchparams1;
    size_t sizeofsearchparams1;
    const void *searchparams2;
    size_t sizeofsearchparams2;
    // attrlist is deliberately not embedded in this public host header.
    uint16_t bitmapcount, reserved;
    uint32_t commonattr, volattr, dirattr, fileattr, forkattr;
};
struct CatalogSearchState {
    uint32_t union_flags, union_layer;
    unsigned char fsstate[548];
} __attribute__((packed));
static_assert(sizeof(CatalogSearchBlock) == 104);
static_assert(offsetof(CatalogSearchBlock, searchparams1) == 48);
static_assert(offsetof(CatalogSearchBlock, bitmapcount) == 80);
static_assert(sizeof(CatalogSearchState) == 556);

int guest_searchfs(const char *, const CatalogSearchBlock *, uint64_t *, uint64_t,
                   uint64_t, CatalogSearchState *);
// NUL-separated UTF-8 filename extensions from the shared UTI package graph.
// An empty buffer registers an empty table. No filename-extension guesses.
int guest_searchfs_set_packages(const char *, size_t);
uintptr_t catalog_search_symbol(const std::string &);
}
