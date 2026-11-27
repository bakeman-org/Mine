/* SPDX-License-Identifier: MIT */
#pragma once
#ifdef __cplusplus
extern "C" {
#endif
typedef enum { preorder, postorder, endorder, leaf } VISIT;
#ifdef _SEARCH_PRIVATE
typedef struct node {
    char *key;
    struct node *llink, *rlink;
} node_t;
#endif
void *tsearch(const void *, void **, int (*)(const void *, const void *));
void *tfind(const void *, void *const *, int (*)(const void *, const void *));
void *tdelete(const void *, void **, int (*)(const void *, const void *));
void twalk(const void *, void (*)(const void *, VISIT, int));
#ifdef __cplusplus
}
#endif
