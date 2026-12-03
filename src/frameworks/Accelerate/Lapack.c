/* SPDX-License-Identifier: MIT */
#define MINE_ACCELERATE_IMPLEMENTATION
#include <Accelerate/Accelerate.h>
#include <mine/lapack.h>

#define LAPACK_ENTRY_POINTS(prefix, T, type) \
int prefix##gesvd_(char *jobu, char *jobvt, int *m, int *n, T *a, int *lda, T *s, T *u, \
                   int *ldu, T *vt, int *ldvt, T *work, int *lwork, int *info) { \
    struct mine_lapack_request request = { \
        .operation=mine_lapack_svd, .precision=type, .rows=*m, .columns=*n, .lda=*lda, \
        .jobu=*jobu, .jobvt=*jobvt, .matrix=a, .singular=s, .u=u, .ldu=*ldu, .vt=vt, .ldvt=*ldvt, .work=work, .lwork=*lwork \
    }; \
    *info=mine_host_lapack(&request); return 0; \
} \
int prefix##getrf_(int *m, int *n, T *a, int *lda, int *pivots, int *info) { \
    struct mine_lapack_request request = { \
        .operation=mine_lapack_lu, .precision=type, .rows=*m, .columns=*n, .matrix=a, .lda=*lda, .pivots=pivots \
    }; \
    *info=mine_host_lapack(&request); return 0; \
} \
int prefix##getri_(int *n, T *a, int *lda, int *pivots, T *work, int *lwork, int *info) { \
    struct mine_lapack_request request = { \
        .operation=mine_lapack_inverse, .precision=type, .columns=*n, .matrix=a, .lda=*lda, .pivots=pivots, .work=work, .lwork=*lwork \
    }; \
    *info=mine_host_lapack(&request); return 0; \
} \
int prefix##syevd_(char *jobz,char *uplo,int *n,T *a,int *lda,T *w,T *work,int *lwork,int *iwork,int *liwork,int *info) { \
    struct mine_lapack_request request = { \
        .operation=mine_lapack_symmetric_eigen, .precision=type, .columns=*n, .matrix=a, .lda=*lda, \
        .jobu=*jobz, .jobvt=*uplo, .singular=w, .work=work, .lwork=*lwork, .pivots=iwork, .ldu=*liwork \
    }; \
    *info=mine_host_lapack(&request); return 0; \
}

LAPACK_ENTRY_POINTS(s, float, mine_lapack_single)
LAPACK_ENTRY_POINTS(d, double, mine_lapack_double)

int zgetrf_(int *m, int *n, __CLPK_doublecomplex *a, int *lda, int *pivots, int *info) {
    struct mine_lapack_request request={.operation=mine_lapack_lu,.precision=mine_lapack_complex_double,
        .rows=*m,.columns=*n,.matrix=a,.lda=*lda,.pivots=pivots};
    *info=mine_host_lapack(&request);
    return 0;
}

int zgetri_(int *n, __CLPK_doublecomplex *a, int *lda, int *pivots,
            __CLPK_doublecomplex *work, int *lwork, int *info) {
    struct mine_lapack_request request={.operation=mine_lapack_inverse,.precision=mine_lapack_complex_double,
        .columns=*n,.matrix=a,.lda=*lda,.pivots=pivots,.work=work,.lwork=*lwork};
    *info=mine_host_lapack(&request);
    return 0;
}

#define DIVIDE_CONQUER(PREFIX, T, PRECISION) \
int PREFIX##gesdd_(char *job, int *m, int *n, T *matrix, int *lda, T *singular, T *u, int *ldu, \
                   T *vt, int *ldvt, T *work, int *lwork, int *iwork, int *info) { \
    struct mine_lapack_request request={.operation=mine_lapack_divide_conquer_svd,.precision=PRECISION, \
        .rows=*m,.columns=*n,.lda=*lda,.ldu=*ldu,.ldvt=*ldvt,.lwork=*lwork,.jobu=*job, \
        .matrix=matrix,.singular=singular,.u=u,.vt=vt,.work=work,.pivots=iwork}; \
    *info=mine_host_lapack(&request); \
    return 0; \
}
DIVIDE_CONQUER(s,float,mine_lapack_single)
DIVIDE_CONQUER(d,double,mine_lapack_double)
#undef DIVIDE_CONQUER

int dgeev_(char *left, char *right, int *n, double *matrix, int *lda, double *real, double *imaginary,
           double *vl, int *ldvl, double *vr, int *ldvr, double *work, int *lwork, int *info) {
    struct mine_lapack_general_eigen_request request={.common={.operation=mine_lapack_general_eigen,
        .precision=mine_lapack_double,.columns=*n,.lda=*lda,.ldu=*ldvl,.ldvt=*ldvr,.lwork=*lwork,
        .jobu=*left,.jobvt=*right,.matrix=matrix,.singular=real,.u=vl,.vt=vr,.work=work},.imaginary=imaginary};
    *info=mine_host_lapack(&request.common);
    return 0;
}

#define LEAST_SQUARES(prefix, T, type) \
int prefix##gels_(char *trans, int *m, int *n, int *nrhs, T *matrix, int *lda, T *rhs, int *ldb, \
                  T *work, int *lwork, int *info) { \
    struct mine_lapack_request request={.operation=mine_lapack_least_squares,.precision=type, \
        .rows=*m,.columns=*n,.lda=*lda,.ldu=*nrhs,.ldvt=*ldb,.jobu=*trans,.matrix=matrix,.u=rhs, \
        .lwork=*lwork,.work=work}; \
    *info=mine_host_lapack(&request); \
    return 0; \
}
LEAST_SQUARES(s, float, mine_lapack_single)
LEAST_SQUARES(d, double, mine_lapack_double)
#undef LEAST_SQUARES

static int solve(int operation,char option,int n,int nrhs,const double *matrix,int lda,
                 const int *pivots,double *rhs,int ldb,double *work,int lwork) {
    struct mine_lapack_request request={.operation=operation,.precision=mine_lapack_double,
        .rows=nrhs,.columns=n,.lda=lda,.ldu=ldb,.lwork=lwork,.jobu=option,
        .matrix=(void *)matrix,.u=rhs,.work=work,.pivots=(int *)pivots};
    return mine_host_lapack(&request);
}

#define FACTOR_POSITIVE_DEFINITE(prefix, T, precision_value) \
int prefix##potrf_(char *uplo,int *n,T *matrix,int *lda,int *info) { \
    struct mine_lapack_request request={.operation=mine_lapack_cholesky,.precision=precision_value, \
        .columns=*n,.lda=*lda,.jobu=*uplo,.matrix=matrix}; \
    *info=mine_host_lapack(&request);return 0; \
} \
int prefix##posv_(char *uplo,int *n,int *nrhs,T *matrix,int *lda,T *rhs,int *ldb,int *info) { \
    struct mine_lapack_request request={.operation=mine_lapack_positive_definite_solve,.precision=precision_value, \
        .rows=*nrhs,.columns=*n,.lda=*lda,.ldu=*ldb,.jobu=*uplo,.matrix=matrix,.u=rhs}; \
    *info=mine_host_lapack(&request);return 0; \
}
FACTOR_POSITIVE_DEFINITE(s,float,mine_lapack_single)
FACTOR_POSITIVE_DEFINITE(d,double,mine_lapack_double)
#undef FACTOR_POSITIVE_DEFINITE

#define QR_FACTORIZATION(prefix, T, precision_value) \
int prefix##geqrf_(int *m,int *n,T *matrix,int *lda,T *tau,T *work,int *lwork,int *info) { \
    struct mine_lapack_request request={.operation=mine_lapack_qr,.precision=precision_value, \
        .rows=*m,.columns=*n,.lda=*lda,.lwork=*lwork,.matrix=matrix,.singular=tau,.work=work}; \
    *info=mine_host_lapack(&request);return 0; \
}
QR_FACTORIZATION(s,float,mine_lapack_single)
QR_FACTORIZATION(d,double,mine_lapack_double)
#undef QR_FACTORIZATION

void sgesv_(const int *n,const int *nrhs,float *matrix,const int *lda,
            int *pivots,float *rhs,const int *ldb,int *info) {
    struct mine_lapack_request request={.operation=mine_lapack_general_solve,.precision=mine_lapack_single,
        .rows=*nrhs,.columns=*n,.lda=*lda,.ldu=*ldb,.matrix=matrix,.u=rhs,.pivots=pivots};
    *info=mine_host_lapack(&request);
}

void dgesv_(const int *n,const int *nrhs,double *matrix,const int *lda,
            int *pivots,double *rhs,const int *ldb,int *info) {
    *info=solve(mine_lapack_general_solve,0,*n,*nrhs,matrix,*lda,pivots,rhs,*ldb,NULL,0);
}
void dgetrs_(const char *trans,const int *n,const int *nrhs,const double *matrix,const int *lda,
             const int *pivots,double *rhs,const int *ldb,int *info) {
    *info=solve(mine_lapack_lu_solve,*trans,*n,*nrhs,matrix,*lda,pivots,rhs,*ldb,NULL,0);
}
void dsysv_(const char *uplo,const int *n,const int *nrhs,double *matrix,const int *lda,
            int *pivots,double *rhs,const int *ldb,double *work,const int *lwork,int *info) {
    *info=solve(mine_lapack_symmetric_solve,*uplo,*n,*nrhs,matrix,*lda,pivots,rhs,*ldb,work,*lwork);
}

void cblas_dgemv(enum CBLAS_ORDER order,enum CBLAS_TRANSPOSE trans,int m,int n,double alpha,
                 const double *a,int lda,const double *x,int incx,double beta,double *y,int incy) {
    mine_host_dgemv(order,trans,m,n,alpha,a,lda,x,incx,beta,y,incy);
}

void mine_cblas_dgemv64(enum CBLAS_ORDER,enum CBLAS_TRANSPOSE,int64_t,int64_t,double,
                       const double *,int64_t,const double *,int64_t,double,double *,int64_t)
    __asm("_cblas_dgemv$NEWLAPACK$ILP64");
void mine_cblas_dgemv64(enum CBLAS_ORDER order,enum CBLAS_TRANSPOSE trans,int64_t m,int64_t n,double alpha,
                       const double *a,int64_t lda,const double *x,int64_t incx,double beta,double *y,int64_t incy) {
    mine_host_dgemv(order,trans,m,n,alpha,a,lda,x,incx,beta,y,incy);
}

#define LAPACK64(name, ...) \
void mine_##name##64(__VA_ARGS__) __asm("_" #name "$NEWLAPACK$ILP64"); \
void mine_##name##64(__VA_ARGS__)

LAPACK64(dgesvd, const char *jobu,const char *jobvt,const int64_t *m,const int64_t *n,double *a,
         const int64_t *lda,double *s,double *u,const int64_t *ldu,double *vt,const int64_t *ldvt,
         double *work,const int64_t *lwork,int64_t *info) {
    struct mine_lapack64_request request={.operation=mine_lapack_svd,.jobu=*jobu,.jobvt=*jobvt,
        .rows=*m,.columns=*n,.lda=*lda,.ldu=*ldu,.ldvt=*ldvt,.lwork=*lwork,
        .matrix=a,.singular=s,.u=u,.vt=vt,.work=work};
    *info=mine_host_lapack64(&request);
}
LAPACK64(dgeev, const char *left,const char *right,const int64_t *n,double *a,const int64_t *lda,
         double *real,double *imaginary,double *vl,const int64_t *ldvl,double *vr,const int64_t *ldvr,
         double *work,const int64_t *lwork,int64_t *info) {
    struct mine_lapack64_request request={.operation=mine_lapack_general_eigen,.jobu=*left,.jobvt=*right,
        .columns=*n,.lda=*lda,.ldu=*ldvl,.ldvt=*ldvr,.lwork=*lwork,
        .matrix=a,.singular=real,.imaginary=imaginary,.u=vl,.vt=vr,.work=work};
    *info=mine_host_lapack64(&request);
}
LAPACK64(dgetrf, const int64_t *m,const int64_t *n,double *a,const int64_t *lda,int64_t *pivots,int64_t *info) {
    struct mine_lapack64_request request={.operation=mine_lapack_lu,.rows=*m,.columns=*n,
        .lda=*lda,.matrix=a,.pivots=pivots};
    *info=mine_host_lapack64(&request);
}
LAPACK64(dgetri, const int64_t *n,double *a,const int64_t *lda,const int64_t *pivots,
         double *work,const int64_t *lwork,int64_t *info) {
    struct mine_lapack64_request request={.operation=mine_lapack_inverse,.columns=*n,.lda=*lda,
        .lwork=*lwork,.matrix=a,.work=work,.pivots=(int64_t *)pivots};
    *info=mine_host_lapack64(&request);
}

static int64_t solve64(int operation,char option,int64_t n,int64_t nrhs,const double *matrix,int64_t lda,
                       const int64_t *pivots,double *rhs,int64_t ldb,double *work,int64_t lwork) {
    struct mine_lapack64_request request={.operation=operation,.jobu=option,
        .rows=nrhs,.columns=n,.lda=lda,.ldu=ldb,.lwork=lwork,
        .matrix=(double *)matrix,.u=rhs,.work=work,.pivots=(int64_t *)pivots};
    return mine_host_lapack64(&request);
}
LAPACK64(dgesv, const int64_t *n,const int64_t *nrhs,double *a,const int64_t *lda,
         int64_t *pivots,double *b,const int64_t *ldb,int64_t *info) {
    *info=solve64(mine_lapack_general_solve,0,*n,*nrhs,a,*lda,pivots,b,*ldb,NULL,0);
}
LAPACK64(dgetrs, const char *trans,const int64_t *n,const int64_t *nrhs,const double *a,
         const int64_t *lda,const int64_t *pivots,double *b,const int64_t *ldb,int64_t *info) {
    *info=solve64(mine_lapack_lu_solve,*trans,*n,*nrhs,a,*lda,pivots,b,*ldb,NULL,0);
}
LAPACK64(dsysv, const char *uplo,const int64_t *n,const int64_t *nrhs,double *a,const int64_t *lda,
         int64_t *pivots,double *b,const int64_t *ldb,double *work,const int64_t *lwork,int64_t *info) {
    *info=solve64(mine_lapack_symmetric_solve,*uplo,*n,*nrhs,a,*lda,pivots,b,*ldb,work,*lwork);
}
LAPACK64(zcgesv, const int64_t *n,const int64_t *nrhs,__CLPK_doublecomplex *a,const int64_t *lda,
         int64_t *pivots,const __CLPK_doublecomplex *b,const int64_t *ldb,__CLPK_doublecomplex *x,
         const int64_t *ldx,__CLPK_doublecomplex *work,__CLPK_complex *single,double *real,
         int64_t *iterations,int64_t *info) {
    struct mine_lapack_mixed64_request request={
        .common={.operation=mine_lapack_complex_mixed_solve,.rows=*nrhs,.columns=*n,.lda=*lda,
                 .ldu=*ldb,.ldvt=*ldx,.pivots=pivots},
        .matrix=(struct mine_lapack_doublecomplex *)a,.rhs=(const struct mine_lapack_doublecomplex *)b,
        .solution=(struct mine_lapack_doublecomplex *)x,.work=(struct mine_lapack_doublecomplex *)work,
        .singleWork=(struct mine_lapack_complex_single *)single,.realWork=real,.iterations=iterations};
    *info=mine_host_lapack64(&request.common);
}
#undef LAPACK64
