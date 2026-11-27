/* SPDX-License-Identifier: MIT -- independently declared public BNNS graph ABI. */
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#define BNNS_MAX_TENSOR_DIMENSION 8
typedef uint32_t BNNSDataType;
enum { BNNSDataTypeFloat16 = 0x10010, BNNSDataTypeFloat32 = 0x10020 };
typedef struct {
    BNNSDataType data_type;
    uint8_t rank;
    ssize_t shape[BNNS_MAX_TENSOR_DIMENSION], stride[BNNS_MAX_TENSOR_DIMENSION];
    void *data;
    size_t data_size_in_bytes;
    const char *name;
} BNNSTensor;
typedef struct {
    void *data;
    size_t size;
} bnns_graph_t, bnns_graph_context_t, bnns_graph_compile_options_t;
typedef uint32_t BNNSGraphArgumentType;
enum { BNNSGraphArgumentTypePointer = 0, BNNSGraphArgumentTypeTensor = 2 };
typedef struct {
    union {
        BNNSTensor *tensor;
        void *data_ptr;
    };
    size_t data_ptr_size;
} bnns_graph_argument_t;
#ifdef __cplusplus
extern "C" {
#endif
bnns_graph_compile_options_t BNNSGraphCompileOptionsMakeDefault(void);
void BNNSGraphCompileOptionsDestroy(bnns_graph_compile_options_t);
void BNNSGraphCompileOptionsSetTargetSingleThread(bnns_graph_compile_options_t, bool);
bool BNNSGraphCompileOptionsGetTargetSingleThread(bnns_graph_compile_options_t);
bnns_graph_t
BNNSGraphCompileFromFile(const char *, const char *,
                         bnns_graph_compile_options_t) __asm__("_BNNSGraphCompileFromFile_v2");
size_t BNNSGraphGetInputCount(bnns_graph_t, const char *);
size_t BNNSGraphGetOutputCount(bnns_graph_t, const char *);
size_t BNNSGraphGetArgumentCount(bnns_graph_t, const char *);
size_t BNNSGraphGetFunctionCount(bnns_graph_t);
int BNNSGraphGetInputNames(bnns_graph_t, const char *, size_t,
                           const char **) __asm__("_BNNSGraphGetInputNames_v2");
int BNNSGraphGetOutputNames(bnns_graph_t, const char *, size_t,
                            const char **) __asm__("_BNNSGraphGetOutputNames_v2");
int BNNSGraphGetArgumentNames(bnns_graph_t, const char *, size_t, const char **);
size_t BNNSGraphGetArgumentPosition(bnns_graph_t, const char *, const char *);
bnns_graph_context_t BNNSGraphContextMake(bnns_graph_t);
void BNNSGraphContextDestroy(bnns_graph_context_t) __asm__("_BNNSGraphContextDestroy_v2");
int BNNSGraphContextSetArgumentType(bnns_graph_context_t, BNNSGraphArgumentType);
int BNNSGraphContextGetTensor(bnns_graph_context_t, const char *, const char *, bool, BNNSTensor *);
size_t
BNNSGraphContextGetWorkspaceSize(bnns_graph_context_t,
                                 const char *) __asm__("_BNNSGraphContextGetWorkspaceSize_v2");
int BNNSGraphContextExecute(bnns_graph_context_t, const char *, size_t, bnns_graph_argument_t *,
                            size_t, char *) __asm__("_BNNSGraphContextExecute_v2");
size_t BNNSTensorGetAllocationSize(const BNNSTensor *);
#ifdef __cplusplus
}
#endif
