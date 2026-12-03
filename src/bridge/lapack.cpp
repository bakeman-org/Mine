// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/lapack.h"
#include <algorithm>
#include <climits>
#include <cstddef>
#include <cstdint>
#include <dlfcn.h>
#include <new>
#include <vector>

extern "C" {
void sgemm_(const char *, const char *, const int *, const int *, const int *, const float *,
            const float *, const int *, const float *, const int *, const float *, float *,
            const int *, size_t, size_t);
void dgemm_(const char *, const char *, const int *, const int *, const int *, const double *,
            const double *, const int *, const double *, const int *, const double *, double *,
            const int *, size_t, size_t);
void cblas_cgemm(int,int,int,int,int,int,const void *,const void *,int,const void *,int,
                 const void *,void *,int);
void cblas_zgemm(int,int,int,int,int,int,const void *,const void *,int,const void *,int,
                 const void *,void *,int);
// LP64 Fortran ABI. GFortran carries CHARACTER lengths after the explicit arguments.
#define DECLARE_LAPACK(P, T) \
void P##gesvd_(const char *, const char *, const int *, const int *, T *, const int *, T *, T *, \
               const int *, T *, const int *, T *, const int *, int *, size_t, size_t); \
void P##getrf_(const int *, const int *, T *, const int *, int *, int *); \
void P##getri_(const int *, T *, const int *, const int *, T *, const int *, int *); \
void P##gesdd_(const char *, const int *, const int *, T *, const int *, T *, T *, const int *, \
               T *, const int *, T *, const int *, int *, int *, size_t); \
void P##syevd_(const char *, const char *, const int *, T *, const int *, T *, T *, const int *, int *, const int *, int *, size_t, size_t); \
void P##gels_(const char *, const int *, const int *, const int *, T *, const int *, T *, const int *, T *, \
              const int *, int *, size_t);
DECLARE_LAPACK(s, float)
DECLARE_LAPACK(d, double)
#undef DECLARE_LAPACK
void dgeev_(const char *, const char *, const int *, double *, const int *, double *, double *, double *,
            const int *, double *, const int *, double *, const int *, int *, size_t, size_t);
void sgesv_(const int *,const int *,float *,const int *,int *,float *,const int *,int *);
void spotrf_(const char *,const int *,float *,const int *,int *,size_t);
void dpotrf_(const char *,const int *,double *,const int *,int *,size_t);
void sposv_(const char *,const int *,const int *,float *,const int *,float *,const int *,int *,size_t);
void dposv_(const char *,const int *,const int *,double *,const int *,double *,const int *,int *,size_t);
void sgeqrf_(const int *,const int *,float *,const int *,float *,float *,const int *,int *);
void dgeqrf_(const int *,const int *,double *,const int *,double *,double *,const int *,int *);
void dgesv_(const int *,const int *,double *,const int *,int *,double *,const int *,int *);
void dgetrs_(const char *,const int *,const int *,const double *,const int *,const int *,double *,
             const int *,int *,size_t);
void dsysv_(const char *,const int *,const int *,double *,const int *,int *,double *,const int *,
            double *,const int *,int *,size_t);
void zgetrf_(const int *, const int *, mine_lapack_doublecomplex *, const int *, int *, int *);
void zgetri_(const int *, mine_lapack_doublecomplex *, const int *, const int *, mine_lapack_doublecomplex *, const int *, int *);
void zcgesv_(const int *,const int *,mine_lapack_doublecomplex *,const int *,int *,
             const mine_lapack_doublecomplex *,const int *,mine_lapack_doublecomplex *,const int *,
             mine_lapack_doublecomplex *,mine_lapack_complex_single *,double *,int *,int *);
int ilaenv_(const int *, const char *, const char *, const int *, const int *, const int *, const int *, size_t, size_t);
}

namespace {
bool transposeMatrix(int operation) { return operation == 112 || operation == 113; }

bool matrixSpan(int rows, int columns, bool rowMajor, int leading, bool used,
                size_t elementSize, uint64_t &bytes) {
    const int minor = rowMajor ? columns : rows;
    const int major = rowMajor ? rows : columns;
    if (leading < std::max(1, minor)) return false;
    bytes = 0;
    if (used && minor && major) {
        const auto elements = uint64_t(major - 1) * leading + minor;
        if (elements > uint64_t(PTRDIFF_MAX) / elementSize) return false;
        bytes = elements * elementSize;
    }
    return true;
}
} // namespace

bool mine_sgemm_spans(const mine_sgemm_request &r, uint64_t (&sizes)[3]) {
    if ((r.order != 101 && r.order != 102) || r.transpose_a < 111 || r.transpose_a > 114 ||
        r.transpose_b < 111 || r.transpose_b > 114 || r.rows < 0 || r.columns < 0 || r.inner < 0)
        return false;
    const bool rowMajor = r.order == 101;
    const bool transposeA = transposeMatrix(r.transpose_a), transposeB = transposeMatrix(r.transpose_b);
    const bool product = r.alpha != 0 && r.inner && r.rows && r.columns;
    return matrixSpan(transposeA ? r.inner : r.rows, transposeA ? r.rows : r.inner,
                      rowMajor, r.lda, product, sizeof(float), sizes[0]) &&
           matrixSpan(transposeB ? r.columns : r.inner, transposeB ? r.inner : r.columns,
                      rowMajor, r.ldb, product, sizeof(float), sizes[1]) &&
           matrixSpan(r.rows, r.columns, rowMajor, r.ldc, product || r.beta != 1, sizeof(float), sizes[2]);
}

bool mine_dgemm_spans(const mine_dgemm_request &r, uint64_t (&sizes)[3]) {
    if ((r.order != 101 && r.order != 102) || r.transpose_a < 111 || r.transpose_a > 114 ||
        r.transpose_b < 111 || r.transpose_b > 114 || r.rows < 0 || r.columns < 0 || r.inner < 0)
        return false;
    const bool rowMajor = r.order == 101;
    const bool transposeA = transposeMatrix(r.transpose_a), transposeB = transposeMatrix(r.transpose_b);
    const bool product = r.alpha != 0 && r.inner && r.rows && r.columns;
    return matrixSpan(transposeA ? r.inner : r.rows, transposeA ? r.rows : r.inner,
                      rowMajor, r.lda, product, sizeof(double), sizes[0]) &&
           matrixSpan(transposeB ? r.columns : r.inner, transposeB ? r.inner : r.columns,
                      rowMajor, r.ldb, product, sizeof(double), sizes[1]) &&
           matrixSpan(r.rows, r.columns, rowMajor, r.ldc, product || r.beta != 1, sizeof(double), sizes[2]);
}

bool mine_complex_gemm_spans(const mine_complex_gemm_request &r, uint64_t (&sizes)[3]) {
    if ((r.order != 101 && r.order != 102) || r.transpose_a < 111 || r.transpose_a > 114 ||
        r.transpose_b < 111 || r.transpose_b > 114 || r.rows < 0 || r.columns < 0 || r.inner < 0 ||
        (r.precision != mine_lapack_single && r.precision != mine_lapack_double))
        return false;
    const size_t elementSize = r.precision == mine_lapack_single ? 2 * sizeof(float) : 2 * sizeof(double);
    const bool rowMajor = r.order == 101;
    const bool transposeA = transposeMatrix(r.transpose_a), transposeB = transposeMatrix(r.transpose_b);
    const bool product = (r.alpha[0] != 0 || r.alpha[1] != 0) && r.inner && r.rows && r.columns;
    return matrixSpan(transposeA ? r.inner : r.rows, transposeA ? r.rows : r.inner,
                      rowMajor, r.lda, product, elementSize, sizes[0]) &&
           matrixSpan(transposeB ? r.columns : r.inner, transposeB ? r.inner : r.columns,
                      rowMajor, r.ldb, product, elementSize, sizes[1]) &&
           matrixSpan(r.rows, r.columns, rowMajor, r.ldc,
                      product || r.beta[0] != 1 || r.beta[1] != 0, elementSize, sizes[2]);
}

extern "C" void mine_host_sgemm(const mine_sgemm_request *request) {
    uint64_t sizes[3];
    if (!request || !mine_sgemm_spans(*request, sizes) || !sizes[2] || !request->c) return;
    auto r = *request;
    if (r.order == 101) {
        // A row-major product becomes its transpose in column-major memory.
        std::swap(r.rows, r.columns);
        std::swap(r.a, r.b);
        std::swap(r.lda, r.ldb);
        std::swap(r.transpose_a, r.transpose_b);
    }
    if (!sizes[0] || !sizes[1]) {
        for (int column = 0; column < r.columns; ++column) {
            auto *output = r.c + ptrdiff_t(column) * r.ldc;
            if (r.beta == 0) std::fill_n(output, r.rows, 0.0f);
            else for (int row = 0; row < r.rows; ++row) output[row] *= r.beta;
        }
        return;
    }
    if (!r.a || !r.b) return;
    const char transA = transposeMatrix(r.transpose_a) ? 'T' : 'N';
    const char transB = transposeMatrix(r.transpose_b) ? 'T' : 'N';
    sgemm_(&transA, &transB, &r.rows, &r.columns, &r.inner, &r.alpha, r.a, &r.lda,
           r.b, &r.ldb, &r.beta, r.c, &r.ldc, 1, 1);
}

extern "C" void mine_host_dgemm(const mine_dgemm_request *request) {
    uint64_t sizes[3];
    if (!request || !mine_dgemm_spans(*request, sizes) || !sizes[2] || !request->c) return;
    auto r = *request;
    if (r.order == 101) {
        std::swap(r.rows, r.columns);
        std::swap(r.a, r.b);
        std::swap(r.lda, r.ldb);
        std::swap(r.transpose_a, r.transpose_b);
    }
    if (!sizes[0] || !sizes[1]) {
        for (int column = 0; column < r.columns; ++column) {
            auto *output = r.c + ptrdiff_t(column) * r.ldc;
            if (r.beta == 0) std::fill_n(output, r.rows, 0.0);
            else for (int row = 0; row < r.rows; ++row) output[row] *= r.beta;
        }
        return;
    }
    if (!r.a || !r.b) return;
    const char transA = transposeMatrix(r.transpose_a) ? 'T' : 'N';
    const char transB = transposeMatrix(r.transpose_b) ? 'T' : 'N';
    dgemm_(&transA, &transB, &r.rows, &r.columns, &r.inner, &r.alpha, r.a, &r.lda,
           r.b, &r.ldb, &r.beta, r.c, &r.ldc, 1, 1);
}

extern "C" void mine_host_complex_gemm(const mine_complex_gemm_request *request) {
    uint64_t sizes[3];
    if (!request || !mine_complex_gemm_spans(*request, sizes) || !sizes[2] || !request->c) return;
    const auto &r = *request;
    if ((sizes[0] && !r.a) || (sizes[1] && !r.b)) return;
    if (r.precision == mine_lapack_single) {
        const float alpha[2] = {static_cast<float>(r.alpha[0]), static_cast<float>(r.alpha[1])};
        const float beta[2] = {static_cast<float>(r.beta[0]), static_cast<float>(r.beta[1])};
        cblas_cgemm(r.order,r.transpose_a,r.transpose_b,r.rows,r.columns,r.inner,
                    alpha,r.a,r.lda,r.b,r.ldb,beta,r.c,r.ldc);
    } else {
        cblas_zgemm(r.order,r.transpose_a,r.transpose_b,r.rows,r.columns,r.inner,
                    r.alpha,r.a,r.lda,r.b,r.ldb,r.beta,r.c,r.ldc);
    }
}

namespace {
char uppercase(char value) {
    return value >= 'a' && value <= 'z' ? static_cast<char>(value - 'a' + 'A') : value;
}
bool svdJob(char value) { return value == 'A' || value == 'S' || value == 'O' || value == 'N'; }

// Host XERBLA implementations may STOP the process. Return the Fortran INFO
// index for rejected arguments before calling the numerical driver.
int checkSVD(const mine_lapack_request &r, char left, char right) {
    if (!svdJob(left)) return -1;
    if (!svdJob(right) || (left == 'O' && right == 'O')) return -2;
    if (r.rows < 0) return -3;
    if (r.columns < 0) return -4;
    if (r.lda < std::max(1, r.rows)) return -6;
    if (r.ldu < 1 || ((left == 'A' || left == 'S') && r.ldu < r.rows)) return -9;
    if (r.ldvt < 1 || (right == 'A' && r.ldvt < r.columns) ||
        (right == 'S' && r.ldvt < std::min(r.columns, r.rows))) return -11;
    return 0;
}
int64_t minimumSVDWork(const mine_lapack_request &r, char left, char right) {
    const int small = std::min(r.rows, r.columns), large = std::max(r.rows, r.columns);
    if (!small) return 1;
    const int64_t bidiagonal = 5LL * small;
    if ((r.rows >= r.columns && left == 'N') || (r.columns > r.rows && right == 'N')) {
        const int selector = 6, zero = 0;
        const char options[2] = {left, right};
        const char *routine = r.precision == mine_lapack_single ? "SGESVD" : "DGESVD";
        const int threshold = ilaenv_(&selector, routine, options, &r.rows, &r.columns, &zero, &zero, 6, 2);
        if (large >= threshold) return bidiagonal;
    }
    return std::max<int64_t>(bidiagonal, 3LL * small + large);
}
template <class T, class LU, class Inverse>
int factorOrInvert(const mine_lapack_request &r, LU lu, Inverse inverse) {
    T *matrix = static_cast<T *>(r.matrix), *work = static_cast<T *>(r.work);
    int info = 0;
    if (r.operation == mine_lapack_lu) {
        if (r.rows < 0) return -1;
        if (r.columns < 0) return -2;
        if (r.lda < std::max(1, r.rows)) return -4;
        lu(&r.rows, &r.columns, matrix, &r.lda, r.pivots, &info);
        return info;
    }
    if (r.operation != mine_lapack_inverse || r.columns < 0) return -1;
    if (r.lda < std::max(1, r.columns)) return -3;
    int length = r.lwork;
    const bool shortWork = length != -1 && length < std::max(1, r.columns);
    if (shortWork) length = -1;
    inverse(&r.columns, matrix, &r.lda, r.pivots, work, &length, &info);
    return shortWork ? -6 : info;
}

int64_t minimumDivideConquerWork(int64_t small, int64_t large, char job) {
    if (!small) return 1;
    if (job != 'N' && small > 32768) return INT64_MAX;
    const int64_t square=small*small;
    const int64_t bidiagonal=job=='N' ? 7*small : 3*square+4*small;
    if (large >= small*11/6) {
        if (job=='N') return bidiagonal+small;
        if (job=='O') return bidiagonal+2*square+3*small;
        if (job=='S') return bidiagonal+square+3*small;
        return square+std::max(3*small+bidiagonal,small+large);
    }
    return 3*small+std::max(large,bidiagonal+(job=='O' ? square : 0));
}

template <class T, class SVD, class LU, class Inverse, class SymmetricEigen, class DivideConquerSVD, class LeastSquares>
int run(const mine_lapack_request &r, SVD svd, LU lu, Inverse inverse, SymmetricEigen symmetricEigen,
        DivideConquerSVD divideConquerSVD, LeastSquares leastSquares) {
    T *matrix=static_cast<T *>(r.matrix), *work=static_cast<T *>(r.work);
    int info=0;
    switch (r.operation) {
    case mine_lapack_svd: {
        const char left=uppercase(r.jobu),right=uppercase(r.jobvt);
        info=checkSVD(r,left,right);
        if (info) return info;
        const bool shortWork=r.lwork!=-1 && r.lwork<minimumSVDWork(r,left,right);
        const int length=shortWork ? -1 : r.lwork;
        svd(&left,&right,&r.rows,&r.columns,matrix,&r.lda,static_cast<T *>(r.singular),
            static_cast<T *>(r.u),&r.ldu,static_cast<T *>(r.vt),&r.ldvt,work,&length,&info,1,1);
        return shortWork ? -13 : info;
    }
    case mine_lapack_lu:
    case mine_lapack_inverse:
        return factorOrInvert<T>(r,lu,inverse);
    case mine_lapack_divide_conquer_svd: {
        const char job=uppercase(r.jobu);
        if (!svdJob(job)) return -1;
        if (r.rows<0) return -2;
        if (r.columns<0) return -3;
        if (r.lda<std::max(1,r.rows)) return -5;
        const int small=std::min(r.rows,r.columns),large=std::max(r.rows,r.columns);
        if (r.ldu<1 || ((job=='A' || job=='S' || (job=='O' && r.rows<r.columns)) && r.ldu<r.rows)) return -8;
        if (r.ldvt<1 || ((job=='A' || (job=='O' && r.rows>=r.columns)) && r.ldvt<r.columns) ||
            (job=='S' && r.ldvt<small)) return -10;
        const int64_t minimum=minimumDivideConquerWork(small,large,job);
        if (minimum>INT_MAX) return -12;
        const bool shortWork=r.lwork!=-1 && r.lwork<minimum;
        const int length=shortWork ? -1 : r.lwork;
        divideConquerSVD(&job,&r.rows,&r.columns,matrix,&r.lda,static_cast<T *>(r.singular),
            static_cast<T *>(r.u),&r.ldu,static_cast<T *>(r.vt),&r.ldvt,work,&length,r.pivots,&info,1);
        return shortWork ? -12 : info;
    }
    case mine_lapack_symmetric_eigen: {
        const char vectors=uppercase(r.jobu), triangle=uppercase(r.jobvt);
        const int64_t n=r.columns;
        if (vectors!='N' && vectors!='V')return -1;
        if (triangle!='U' && triangle!='L')return -2;
        if (n<0)return -3;
        if (r.lda<std::max(1,r.columns))return -5;
        const int64_t minWork=n<=1 ? 1 : vectors=='N' ? 2*n+1 :
            n>=32768 ? INT64_MAX : 1+6*n+2*n*n;
        const int64_t minIntegers=n>1 && vectors=='V' ? 3+5*n : 1;
        if (minWork>INT_MAX)return -8;
        const bool query=r.lwork==-1 || r.ldu==-1;
        int shortWork=0;
        if (!query && r.lwork<minWork)shortWork=-8;
        else if (!query && r.ldu<minIntegers)shortWork=-10;
        const int length=shortWork ? -1 : r.lwork;
        symmetricEigen(&vectors,&triangle,&r.columns,matrix,&r.lda,static_cast<T *>(r.singular),
                       work,&length,r.pivots,&r.ldu,&info,1,1);
        return shortWork ? shortWork : info;
    }
    case mine_lapack_general_eigen:
        break;
    case mine_lapack_general_solve:
    case mine_lapack_lu_solve:
    case mine_lapack_symmetric_solve:
    case mine_lapack_complex_mixed_solve:
        break;
    case mine_lapack_least_squares: {
        const char trans = uppercase(r.jobu);
        const int rhs = r.ldu;
        const int64_t mn = std::min(r.rows, r.columns);
        if (trans != 'N' && trans != 'T') return -1;
        if (r.rows < 0) return -2;
        if (r.columns < 0) return -3;
        if (rhs < 0) return -4;
        if (r.lda < std::max(1, r.rows)) return -6;
        if (r.ldvt < std::max({1, r.rows, r.columns})) return -8;
        const int64_t minimum = std::max<int64_t>(1, mn + std::max<int64_t>(mn, rhs));
        if (minimum > INT_MAX) return -10;
        const bool shortWork = r.lwork != -1 && r.lwork < minimum;
        const int length = shortWork ? -1 : r.lwork;
        leastSquares(&trans, &r.rows, &r.columns, &rhs, matrix, &r.lda, static_cast<T *>(r.u),
                     &r.ldvt, work, &length, &info, 1);
        return shortWork ? -10 : info;
    }
    }
    return -1;
}

int generalEigen(const mine_lapack_general_eigen_request &request) {
    const mine_lapack_request &r=request.common;
    const char left=uppercase(r.jobu),right=uppercase(r.jobvt);
    const int size=r.columns;
    if (left!='N' && left!='V') return -1;
    if (right!='N' && right!='V') return -2;
    if (size<0) return -3;
    if (r.lda<std::max(1,size)) return -5;
    if (r.ldu<1 || (left=='V' && r.ldu<size)) return -9;
    if (r.ldvt<1 || (right=='V' && r.ldvt<size)) return -11;
    const int64_t minimum=std::max<int64_t>(1,(left=='V' || right=='V' ? 4LL : 3LL)*size);
    if (minimum>INT_MAX) return -13;
    const bool shortWork=r.lwork!=-1 && r.lwork<minimum;
    const int length=shortWork ? -1 : r.lwork;
    int info=0;
    dgeev_(&left,&right,&size,static_cast<double *>(r.matrix),&r.lda,static_cast<double *>(r.singular),
           request.imaginary,static_cast<double *>(r.u),&r.ldu,static_cast<double *>(r.vt),&r.ldvt,
           static_cast<double *>(r.work),&length,&info,1,1);
    return shortWork ? -13 : info;
}

template <class T, class Factor>
int factorPositiveDefinite(const mine_lapack_request &r,Factor factor) {
    const char triangle=uppercase(r.jobu);
    const int n=r.columns;
    if (triangle!='U' && triangle!='L') return -1;
    if (n<0) return -2;
    if (r.lda<std::max(1,n)) return -4;
    int info=0;
    factor(&triangle,&n,static_cast<T *>(r.matrix),&r.lda,&info,1);
    return info;
}

template <class T, class Solve>
int solvePositiveDefinite(const mine_lapack_request &r,Solve solve) {
    const char triangle=uppercase(r.jobu);
    const int n=r.columns,nrhs=r.rows;
    if (triangle!='U' && triangle!='L') return -1;
    if (n<0) return -2;
    if (nrhs<0) return -3;
    if (r.lda<std::max(1,n)) return -5;
    if (r.ldu<std::max(1,n)) return -7;
    int info=0;
    solve(&triangle,&n,&nrhs,static_cast<T *>(r.matrix),&r.lda,static_cast<T *>(r.u),&r.ldu,&info,1);
    return info;
}

template <class T, class Factor>
int factorQR(const mine_lapack_request &r,Factor factor) {
    if (r.rows<0) return -2;
    if (r.columns<0) return -3;
    if (r.lda<std::max(1,r.rows)) return -5;
    if (r.lwork!=-1 && r.lwork<std::max(1,r.columns)) return -8;
    int info=0,work=r.lwork;
    factor(&r.rows,&r.columns,static_cast<T *>(r.matrix),&r.lda,static_cast<T *>(r.singular),
           static_cast<T *>(r.work),&work,&info);
    return info;
}

template <class Integer, class Solve, class SolveLU, class SolveSymmetric>
Integer solveSystem(int operation,char option,Integer n,Integer rhsCount,double *matrix,Integer lda,
                    Integer *pivots,double *rhs,Integer ldb,double *work,Integer workCount,
                    Solve solve,SolveLU solveLU,SolveSymmetric solveSymmetric) {
    const bool general = operation == mine_lapack_general_solve;
    const bool useLU = operation == mine_lapack_lu_solve;
    const Integer shift = general ? 0 : 1;
    option = uppercase(option);
    if (!general && !(useLU ? option=='N'||option=='T'||option=='C' : option=='U'||option=='L')) return -1;
    if (n<0) return -1-shift;
    if (rhsCount<0) return -2-shift;
    if (lda<std::max<Integer>(1,n)) return -4-shift;
    if (ldb<std::max<Integer>(1,n)) return -7-shift;
    Integer info = 0;
    if (general)
        solve(&n,&rhsCount,matrix,&lda,pivots,rhs,&ldb,&info);
    else if (useLU)
        solveLU(&option,&n,&rhsCount,matrix,&lda,pivots,rhs,&ldb,&info,1);
    else {
        if (workCount!=-1 && workCount<1) return -10;
        solveSymmetric(&option,&n,&rhsCount,matrix,&lda,pivots,rhs,&ldb,work,&workCount,&info,1);
    }
    return info;
}

using I64 = int64_t;
I64 complexMixedSolve(const mine_lapack_mixed64_request &request) {
    using Double = mine_lapack_doublecomplex;
    using Single = mine_lapack_complex_single;
    using Driver = void (*)(const I64 *,const I64 *,Double *,const I64 *,I64 *,const Double *,const I64 *,
                            Double *,const I64 *,Double *,Single *,double *,I64 *,I64 *);
    static const auto solve=reinterpret_cast<Driver>(dlsym(RTLD_DEFAULT,"zcgesv_64_"));
    const auto &r=request.common;
    const I64 n=r.columns,nrhs=r.rows;
    if (n<0) return -1;
    if (nrhs<0) return -2;
    if (r.lda<std::max<I64>(1,n)) return -4;
    if (r.ldu<std::max<I64>(1,n)) return -7;
    if (r.ldvt<std::max<I64>(1,n)) return -9;
    if (solve) {
        I64 info=0;
        solve(&n,&nrhs,request.matrix,&r.lda,r.pivots,request.rhs,&r.ldu,request.solution,&r.ldvt,
              request.work,request.singleWork,request.realWork,request.iterations,&info);
        return info;
    }
    if (n>INT_MAX) return -1;
    if (nrhs>INT_MAX) return -2;
    if (r.lda>INT_MAX) return -4;
    if (r.ldu>INT_MAX) return -7;
    if (r.ldvt>INT_MAX) return -9;
    try {
        const int columns=static_cast<int>(n), rightCount=static_cast<int>(nrhs), lda=static_cast<int>(r.lda);
        const int ldb=static_cast<int>(r.ldu),ldx=static_cast<int>(r.ldvt);
        std::vector<int> pivots(columns);
        int info=0,iterations=0;
        zcgesv_(&columns,&rightCount,request.matrix,&lda,pivots.data(),request.rhs,&ldb,request.solution,
                 &ldx,request.work,request.singleWork,request.realWork,&iterations,&info);
        *request.iterations=iterations;
        if (info>=0)for (int i=0;i<columns;++i)r.pivots[i]=pivots[i];
        return info;
    } catch (const std::bad_alloc &) { return -5; }
}

struct Lapack64 {
    // Many Linux deployments ship both widths from Netlib under these names.
    using SVD = void (*)(const char *,const char *,const I64 *,const I64 *,double *,const I64 *,
                         double *,double *,const I64 *,double *,const I64 *,double *,const I64 *,I64 *,size_t,size_t);
    using Eigen = void (*)(const char *,const char *,const I64 *,double *,const I64 *,double *,double *,
                           double *,const I64 *,double *,const I64 *,double *,const I64 *,I64 *,size_t,size_t);
    using LU = void (*)(const I64 *,const I64 *,double *,const I64 *,I64 *,I64 *);
    using Inverse = void (*)(const I64 *,double *,const I64 *,const I64 *,double *,const I64 *,I64 *);
    using Solve = void (*)(const I64 *,const I64 *,double *,const I64 *,I64 *,double *,const I64 *,I64 *);
    using SolveLU = void (*)(const char *,const I64 *,const I64 *,const double *,const I64 *,const I64 *,
                              double *,const I64 *,I64 *,size_t);
    using SolveSymmetric = void (*)(const char *,const I64 *,const I64 *,double *,const I64 *,I64 *,
                                     double *,const I64 *,double *,const I64 *,I64 *,size_t);
    using Environment = I64 (*)(const I64 *,const char *,const char *,const I64 *,const I64 *,const I64 *,
                                 const I64 *,size_t,size_t);

    SVD svd = reinterpret_cast<SVD>(dlsym(RTLD_DEFAULT,"dgesvd_64_"));
    Eigen eigen = reinterpret_cast<Eigen>(dlsym(RTLD_DEFAULT,"dgeev_64_"));
    LU lu = reinterpret_cast<LU>(dlsym(RTLD_DEFAULT,"dgetrf_64_"));
    Inverse inverse = reinterpret_cast<Inverse>(dlsym(RTLD_DEFAULT,"dgetri_64_"));
    Solve solve = reinterpret_cast<Solve>(dlsym(RTLD_DEFAULT,"dgesv_64_"));
    SolveLU solveLU = reinterpret_cast<SolveLU>(dlsym(RTLD_DEFAULT,"dgetrs_64_"));
    SolveSymmetric solveSymmetric = reinterpret_cast<SolveSymmetric>(dlsym(RTLD_DEFAULT,"dsysv_64_"));
    Environment environment = reinterpret_cast<Environment>(dlsym(RTLD_DEFAULT,"ilaenv_64_"));

    bool supports(int operation) const {
        switch (operation) {
        case mine_lapack_svd: return svd && environment;
        case mine_lapack_general_eigen: return eigen;
        case mine_lapack_lu: return lu;
        case mine_lapack_inverse: return inverse;
        case mine_lapack_general_solve: return solve;
        case mine_lapack_lu_solve: return solveLU;
        case mine_lapack_symmetric_solve: return solveSymmetric;
        default: return false;
        }
    }
};

// These amounts are checked before entering host LAPACK, whose XERBLA may
// terminate the process if passed an unsupported signed workspace length.
I64 workSize(I64 count,I64 multiplier,I64 additional) {
    if (count > (INT64_MAX-additional)/multiplier) return INT64_MAX;
    return count*multiplier+additional;
}

I64 run64(const Lapack64 &lapack,const mine_lapack64_request &r) {
    const I64 n = r.columns;
    const char left = uppercase(r.jobu), right = uppercase(r.jobvt);
    I64 info = 0;
    switch (r.operation) {
    case mine_lapack_svd: {
        const I64 small = std::min(n,r.rows), large = std::max(n,r.rows);
        if (!svdJob(left)) return -1;
        if (!svdJob(right) || (left=='O' && right=='O')) return -2;
        if (r.rows<0) return -3;
        if (n<0) return -4;
        if (r.lda<std::max<I64>(1,r.rows)) return -6;
        if (r.ldu<1 || ((left=='A'||left=='S') && r.ldu<r.rows)) return -9;
        if (r.ldvt<1 || (right=='A' && r.ldvt<n) || (right=='S' && r.ldvt<small)) return -11;
        I64 minimum = 1;
        if (small) {
            minimum = workSize(small,5,0);
            I64 threshold = INT64_MAX;
            if ((r.rows>=n && left=='N') || (n>r.rows && right=='N')) {
                const I64 selector=6,zero=0;
                const char options[]={left,right};
                threshold=lapack.environment(&selector,"DGESVD",options,&r.rows,&n,&zero,&zero,6,2);
                if (large>=threshold) threshold=0;
            }
            if (threshold) minimum=std::max(minimum,workSize(small,3,large));
        }
        if (minimum==INT64_MAX) return -13;
        const bool shortWork=r.lwork!=-1 && r.lwork<minimum;
        const I64 count=shortWork ? -1 : r.lwork;
        lapack.svd(&left,&right,&r.rows,&n,r.matrix,&r.lda,r.singular,r.u,&r.ldu,r.vt,&r.ldvt,
                   r.work,&count,&info,1,1);
        return shortWork ? -13 : info;
    }
    case mine_lapack_general_eigen: {
        if (left!='N' && left!='V') return -1;
        if (right!='N' && right!='V') return -2;
        if (n<0) return -3;
        if (r.lda<std::max<I64>(1,n)) return -5;
        if (r.ldu<1 || (left=='V' && r.ldu<n)) return -9;
        if (r.ldvt<1 || (right=='V' && r.ldvt<n)) return -11;
        const I64 minimum=std::max<I64>(1,workSize(n,(left=='V'||right=='V')?4:3,0));
        if (minimum==INT64_MAX) return -13;
        const bool shortWork=r.lwork!=-1 && r.lwork<minimum;
        const I64 count=shortWork ? -1 : r.lwork;
        lapack.eigen(&left,&right,&n,r.matrix,&r.lda,r.singular,r.imaginary,r.u,&r.ldu,r.vt,&r.ldvt,
                     r.work,&count,&info,1,1);
        return shortWork ? -13 : info;
    }
    case mine_lapack_lu:
        if (r.rows<0) return -1;
        if (n<0) return -2;
        if (r.lda<std::max<I64>(1,r.rows)) return -4;
        lapack.lu(&r.rows,&n,r.matrix,&r.lda,r.pivots,&info);
        return info;
    case mine_lapack_inverse: {
        if (n<0) return -1;
        if (r.lda<std::max<I64>(1,n)) return -3;
        const bool shortWork=r.lwork!=-1 && r.lwork<std::max<I64>(1,n);
        const I64 count=shortWork ? -1 : r.lwork;
        lapack.inverse(&n,r.matrix,&r.lda,r.pivots,r.work,&count,&info);
        return shortWork ? -6 : info;
    }
    default:
        return solveSystem(r.operation,r.jobu,n,r.rows,r.matrix,r.lda,r.pivots,r.u,r.ldu,r.work,r.lwork,
                           lapack.solve,lapack.solveLU,lapack.solveSymmetric);
    }
}

int fallback64(const mine_lapack64_request &r) {
    const auto fits=[](I64 value) { return value>=INT_MIN && value<=INT_MAX; };
    // Preserve LAPACK's argument positions when a host provides only LP64.
    int rows=0,columns=0,lda=0,ldu=0,ldvt=0,lwork=0;
    switch (r.operation) {
    case mine_lapack_svd:
        if (!fits(r.rows)) return -3;
        if (!fits(r.columns)) return -4;
        if (!fits(r.lda)) return -6;
        if (!fits(r.ldu)) return -9;
        if (!fits(r.ldvt)) return -11;
        if (!fits(r.lwork)) return -13;
        break;
    case mine_lapack_general_eigen:
        if (!fits(r.columns)) return -3;
        if (!fits(r.lda)) return -5;
        if (!fits(r.ldu)) return -9;
        if (!fits(r.ldvt)) return -11;
        if (!fits(r.lwork)) return -13;
        break;
    case mine_lapack_lu:
        if (!fits(r.rows)) return -1;
        if (!fits(r.columns)) return -2;
        if (!fits(r.lda)) return -4;
        break;
    case mine_lapack_inverse:
        if (!fits(r.columns)) return -1;
        if (!fits(r.lda)) return -3;
        if (!fits(r.lwork)) return -6;
        break;
    case mine_lapack_general_solve:
    case mine_lapack_lu_solve:
    case mine_lapack_symmetric_solve: {
        const int shift = r.operation==mine_lapack_general_solve ? 0 : 1;
        if (!fits(r.columns)) return -1-shift;
        if (!fits(r.rows)) return -2-shift;
        if (!fits(r.lda)) return -4-shift;
        if (!fits(r.ldu)) return -7-shift;
        if (!fits(r.lwork)) return -10;
        break;
    }
    default: return -1;
    }
    rows=static_cast<int>(r.rows);columns=static_cast<int>(r.columns);lda=static_cast<int>(r.lda);
    ldu=static_cast<int>(r.ldu);ldvt=static_cast<int>(r.ldvt);lwork=static_cast<int>(r.lwork);
    int count = 0, pivotArgument = 0;
    bool input = false;
    switch (r.operation) {
    case mine_lapack_lu:
        if (lda>=std::max(1,rows)) count=std::min(rows,columns);
        pivotArgument=5;break;
    case mine_lapack_inverse:
        if (lda>=std::max(1,columns) && lwork>=std::max(1,columns)) count=columns;
        pivotArgument=4;input=true;break;
    case mine_lapack_lu_solve:
        if (rows>0 && lda>=std::max(1,columns) && ldu>=std::max(1,columns)) count=columns;
        pivotArgument=6;input=true;break;
    case mine_lapack_general_solve:
    case mine_lapack_symmetric_solve:
        if (rows>=0 && lda>=std::max(1,columns) && ldu>=std::max(1,columns) &&
            (r.operation==mine_lapack_general_solve || lwork>=1)) count=columns;
        pivotArgument=r.operation==mine_lapack_general_solve ? 5 : 6;
        break;
    default: break;
    }
    try {
        const size_t slots=static_cast<size_t>(std::max(count,0));
        std::vector<int> pivots(slots);
        if (slots && !r.pivots) return -pivotArgument;
        if (input) for (size_t i=0;i<slots;++i) {
            if (!fits(r.pivots[i])) return -pivotArgument;
            pivots[i]=static_cast<int>(r.pivots[i]);
        }
        const mine_lapack_general_eigen_request request{
            {r.operation,mine_lapack_double,rows,columns,lda,ldu,ldvt,lwork,r.jobu,r.jobvt,
             r.matrix,r.singular,r.u,r.vt,r.work,pivots.data()},r.imaginary};
        const int info=mine_host_lapack(&request.common);
        if (!input && info>=0)
            for (size_t i=0;i<slots;++i) r.pivots[i]=pivots[i];
        return info;
    } catch (const std::bad_alloc &) {
        return -pivotArgument;
    }
}

template <class I>
using Gemv = void (*)(const char *,const I *,const I *,const double *,const double *,const I *,
                       const double *,const I *,const double *,double *,const I *,size_t);

bool validVectorSpan(I64 count,I64 stride) {
    I64 end;
    constexpr I64 limit=PTRDIFF_MAX/sizeof(double);
    return !__builtin_mul_overflow(count-1,stride,&end) && end>=-limit && end<=limit;
}
} // namespace

extern "C" int mine_host_lapack(const mine_lapack_request *request) {
    if (!request) return -1;
    if (request->operation==mine_lapack_general_eigen && request->precision==mine_lapack_double)
        return generalEigen(*reinterpret_cast<const mine_lapack_general_eigen_request *>(request));
    switch (request->operation) {
    case mine_lapack_cholesky:
        if (request->precision==mine_lapack_single) return factorPositiveDefinite<float>(*request,spotrf_);
        if (request->precision==mine_lapack_double) return factorPositiveDefinite<double>(*request,dpotrf_);
        return -1;
    case mine_lapack_positive_definite_solve:
        if (request->precision==mine_lapack_single) return solvePositiveDefinite<float>(*request,sposv_);
        if (request->precision==mine_lapack_double) return solvePositiveDefinite<double>(*request,dposv_);
        return -1;
    case mine_lapack_qr:
        if (request->precision==mine_lapack_single) return factorQR<float>(*request,sgeqrf_);
        if (request->precision==mine_lapack_double) return factorQR<double>(*request,dgeqrf_);
        return -1;
    default:
        break;
    }
    if (request->precision==mine_lapack_single && request->operation==mine_lapack_general_solve) {
        const int n=request->columns,nrhs=request->rows;
        if (n<0) return -1;
        if (nrhs<0) return -2;
        if (request->lda<std::max(1,n)) return -4;
        if (request->ldu<std::max(1,n)) return -7;
        int info=0;
        sgesv_(&n,&nrhs,static_cast<float *>(request->matrix),&request->lda,request->pivots,
               static_cast<float *>(request->u),&request->ldu,&info);
        return info;
    }
    if (request->precision==mine_lapack_double &&
        (request->operation==mine_lapack_general_solve || request->operation==mine_lapack_lu_solve ||
         request->operation==mine_lapack_symmetric_solve))
        return solveSystem(request->operation,request->jobu,request->columns,request->rows,
            static_cast<double *>(request->matrix),request->lda,request->pivots,static_cast<double *>(request->u),
            request->ldu,static_cast<double *>(request->work),request->lwork,dgesv_,dgetrs_,dsysv_);
    switch (request->precision) {
    case mine_lapack_single: return run<float>(*request,sgesvd_,sgetrf_,sgetri_,ssyevd_,sgesdd_,sgels_);
    case mine_lapack_double: return run<double>(*request,dgesvd_,dgetrf_,dgetri_,dsyevd_,dgesdd_,dgels_);
    case mine_lapack_complex_double: return factorOrInvert<mine_lapack_doublecomplex>(*request,zgetrf_,zgetri_);
    default: return -1;
    }
}

extern "C" int64_t mine_host_lapack64(const mine_lapack64_request *request) {
    if (!request) return -1;
    if (request->operation==mine_lapack_complex_mixed_solve)
        return complexMixedSolve(*reinterpret_cast<const mine_lapack_mixed64_request *>(request));
    static const Lapack64 lapack;
    return lapack.supports(request->operation) ? run64(lapack,*request) : fallback64(*request);
}

extern "C" void mine_host_dgemv(int order,int transpose,I64 rows,I64 columns,double alpha,
                                const double *a,I64 lda,const double *x,I64 incx,
                                double beta,double *y,I64 incy) {
    if ((order!=101 && order!=102) || transpose<111 || transpose>114 ||
        rows<1 || columns<1 || !incx || !incy) return;
    bool transposed=transpose==112 || transpose==113;
    if (order==101) {
        std::swap(rows,columns);
        transposed=!transposed;
    }
    const I64 nx=transposed ? rows : columns, ny=transposed ? columns : rows;
    I64 last;
    if (lda<rows || __builtin_mul_overflow(columns-1,lda,&last) ||
        last>static_cast<I64>(PTRDIFF_MAX/sizeof(double))-rows+1 ||
        !validVectorSpan(nx,incx) || !validVectorSpan(ny,incy)) return;
    const char trans=transposed?'T':'N';
    static const auto gemv64=reinterpret_cast<Gemv<I64>>(dlsym(RTLD_DEFAULT,"dgemv_64_"));
    if (gemv64) {
        gemv64(&trans,&rows,&columns,&alpha,a,&lda,x,&incx,&beta,y,&incy,1);
        return;
    }
    static const auto gemv=reinterpret_cast<Gemv<int>>(dlsym(RTLD_DEFAULT,"dgemv_"));
    if (gemv && rows<=INT_MAX && columns<=INT_MAX && lda<=INT_MAX &&
        incx>=INT_MIN && incx<=INT_MAX && incy>=INT_MIN && incy<=INT_MAX) {
        const int m=static_cast<int>(rows),n=static_cast<int>(columns),ld=static_cast<int>(lda);
        const int ix=static_cast<int>(incx),iy=static_cast<int>(incy);
        gemv(&trans,&m,&n,&alpha,a,&ld,x,&ix,&beta,y,&iy,1);
        return;
    }
    const I64 firstX=incx<0 ? (1-nx)*incx : 0, firstY=incy<0 ? (1-ny)*incy : 0;
    for (I64 i=0;i<ny;++i) {
        double &value=y[firstY+i*incy];
        value=beta==0 ? 0 : beta*value;
        if (alpha==0) continue;
        double dot=0;
        for (I64 j=0;j<nx;++j)
            dot+=(transposed ? a[i*lda+j] : a[j*lda+i])*x[firstX+j*incx];
        value+=alpha*dot;
    }
}
