/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>

enum mine_lapack_operation { mine_lapack_svd, mine_lapack_lu, mine_lapack_inverse, mine_lapack_symmetric_eigen,
    mine_lapack_divide_conquer_svd, mine_lapack_general_eigen, mine_lapack_least_squares,
    mine_lapack_general_solve, mine_lapack_lu_solve, mine_lapack_symmetric_solve, mine_lapack_complex_mixed_solve,
    mine_lapack_cholesky, mine_lapack_positive_definite_solve, mine_lapack_qr };
enum mine_lapack_precision { mine_lapack_single, mine_lapack_double, mine_lapack_complex_double };
struct mine_lapack_doublecomplex { double real, imaginary; };
struct mine_lapack_request {
    int32_t operation, precision, rows, columns, lda, ldu, ldvt, lwork;
    char jobu, jobvt;
    void *matrix, *singular, *u, *vt, *work;
    int32_t *pivots;
};
struct mine_lapack_general_eigen_request {
    struct mine_lapack_request common;
    double *imaginary;
};
struct mine_lapack64_request {
    int32_t operation;
    char jobu, jobvt;
    int64_t rows, columns, lda, ldu, ldvt, lwork;
    double *matrix, *singular, *imaginary, *u, *vt, *work;
    int64_t *pivots;
};
struct mine_lapack_complex_single { float real, imaginary; };
struct mine_lapack_mixed64_request {
    struct mine_lapack64_request common;
    struct mine_lapack_doublecomplex *matrix, *solution, *work;
    const struct mine_lapack_doublecomplex *rhs;
    struct mine_lapack_complex_single *singleWork;
    double *realWork;
    int64_t *iterations;
};

struct mine_sgemm_request {
    int32_t order, transpose_a, transpose_b, rows, columns, inner, lda, ldb, ldc;
    float alpha, beta;
    const float *a, *b;
    float *c;
};

struct mine_dgemm_request {
    int32_t order, transpose_a, transpose_b, rows, columns, inner, lda, ldb, ldc;
    double alpha, beta;
    const double *a, *b;
    double *c;
};

struct mine_complex_gemm_request {
    int32_t order, transpose_a, transpose_b, rows, columns, inner, lda, ldb, ldc;
    int32_t precision;
    double alpha[2], beta[2];
    const void *a, *b;
    void *c;
};

#ifdef __cplusplus
// Byte spans from each matrix base, or zero for unused operands.
bool mine_sgemm_spans(const mine_sgemm_request &, uint64_t (&sizes)[3]);
bool mine_dgemm_spans(const mine_dgemm_request &, uint64_t (&sizes)[3]);
bool mine_complex_gemm_spans(const mine_complex_gemm_request &, uint64_t (&sizes)[3]);
extern "C" {
#endif
int mine_host_lapack(const struct mine_lapack_request *request);
int64_t mine_host_lapack64(const struct mine_lapack64_request *request);
void mine_host_dgemv(int order,int transpose,int64_t rows,int64_t columns,double alpha,
                     const double *a,int64_t lda,const double *x,int64_t incx,
                     double beta,double *y,int64_t incy);
void mine_host_sgemm(const struct mine_sgemm_request *request);
void mine_host_dgemm(const struct mine_dgemm_request *request);
void mine_host_complex_gemm(const struct mine_complex_gemm_request *request);
#ifdef __cplusplus
}
#endif
