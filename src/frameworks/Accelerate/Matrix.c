/* SPDX-License-Identifier: MIT -- coefficients derived from the public BT.601
 * Kr=.299,Kb=.114 and BT.709 Kr=.2126,Kb=.0722 equations, independent of Apple.
 * Range/bias scaling belongs to conversion information, not these matrices.
 */
#include <Accelerate/Accelerate.h>
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <mine/lapack.h>
#define MATRIX(tag,kr,kb) \
static const vImage_ARGBToYpCbCrMatrix rgb_##tag={kr,1-(kr)-(kb),kb,-(kr)/(2*(1-(kb))),-(1-(kr)-(kb))/(2*(1-(kb))),.5,-(1-(kr)-(kb))/(2*(1-(kr))),-(kb)/(2*(1-(kr)))}; \
static const vImage_YpCbCrToARGBMatrix yuv_##tag={1,2*(1-(kr)),-2*(kr)*(1-(kr))/(1-(kr)-(kb)),-2*(kb)*(1-(kb))/(1-(kr)-(kb)),2*(1-(kb))}; \
const vImage_ARGBToYpCbCrMatrix *kvImage_ARGBToYpCbCrMatrix_ITU_R_##tag=&rgb_##tag; \
const vImage_YpCbCrToARGBMatrix *kvImage_YpCbCrToARGBMatrix_ITU_R_##tag=&yuv_##tag;
MATRIX(601_4,.299,.114)
MATRIX(709_2,.2126,.0722)

void cblas_sgemm(enum CBLAS_ORDER order, enum CBLAS_TRANSPOSE trans_a,
                 enum CBLAS_TRANSPOSE trans_b, int rows, int columns, int inner,
                 float alpha, const float *a, int lda, const float *b, int ldb,
                 float beta, float *c, int ldc) {
    const struct mine_sgemm_request request = {
        .order = order, .transpose_a = trans_a, .transpose_b = trans_b,
        .rows = rows, .columns = columns, .inner = inner, .lda = lda, .ldb = ldb, .ldc = ldc,
        .alpha = alpha, .beta = beta, .a = a, .b = b, .c = c
    };
    mine_host_sgemm(&request);
}

void cblas_dgemm(enum CBLAS_ORDER order, enum CBLAS_TRANSPOSE trans_a,
                 enum CBLAS_TRANSPOSE trans_b, int rows, int columns, int inner,
                 double alpha, const double *a, int lda, const double *b, int ldb,
                 double beta, double *c, int ldc) {
    const struct mine_dgemm_request request = {
        .order = order, .transpose_a = trans_a, .transpose_b = trans_b,
        .rows = rows, .columns = columns, .inner = inner, .lda = lda, .ldb = ldb, .ldc = ldc,
        .alpha = alpha, .beta = beta, .a = a, .b = b, .c = c
    };
    mine_host_dgemm(&request);
}

void cblas_cgemm(enum CBLAS_ORDER order, enum CBLAS_TRANSPOSE trans_a,
                 enum CBLAS_TRANSPOSE trans_b, int rows, int columns, int inner,
                 const void *alpha, const void *a, int lda, const void *b, int ldb,
                 const void *beta, void *c, int ldc) {
    const __CLPK_complex *alpha_complex = alpha, *beta_complex = beta;
    const struct mine_complex_gemm_request request = {
        .order = order, .transpose_a = trans_a, .transpose_b = trans_b,
        .rows = rows, .columns = columns, .inner = inner, .lda = lda, .ldb = ldb, .ldc = ldc,
        .precision = mine_lapack_single,
        .alpha = {alpha_complex->r, alpha_complex->i}, .beta = {beta_complex->r, beta_complex->i},
        .a = a, .b = b, .c = c
    };
    mine_host_complex_gemm(&request);
}

void cblas_zgemm(enum CBLAS_ORDER order, enum CBLAS_TRANSPOSE trans_a,
                 enum CBLAS_TRANSPOSE trans_b, int rows, int columns, int inner,
                 const void *alpha, const void *a, int lda, const void *b, int ldb,
                 const void *beta, void *c, int ldc) {
    const __CLPK_doublecomplex *alpha_complex = alpha, *beta_complex = beta;
    const struct mine_complex_gemm_request request = {
        .order = order, .transpose_a = trans_a, .transpose_b = trans_b,
        .rows = rows, .columns = columns, .inner = inner, .lda = lda, .ldb = ldb, .ldc = ldc,
        .precision = mine_lapack_double,
        .alpha = {alpha_complex->r, alpha_complex->i}, .beta = {beta_complex->r, beta_complex->i},
        .a = a, .b = b, .c = c
    };
    mine_host_complex_gemm(&request);
}

#define MATRIX_MOVE(name,T) \
void name(const T *source,T *destination,vDSP_Length columns,vDSP_Length rows, \
          vDSP_Length sourcePitch,vDSP_Length destinationPitch) { \
    if (!columns || !rows) return; \
    for (vDSP_Length row=0;row<rows;++row) \
        memmove(destination+row*destinationPitch,source+row*sourcePitch,columns*sizeof(T)); \
}
MATRIX_MOVE(vDSP_mmov,float)
MATRIX_MOVE(vDSP_mmovD,double)
#undef MATRIX_MOVE

#define ELEMENT(v,i,stride) ((v)[(vDSP_Stride)(i)*(stride)])

void vDSP_mmulD(const double *a,vDSP_Stride ia,const double *b,vDSP_Stride ib,
                double *c,vDSP_Stride ic,vDSP_Length m,vDSP_Length n,vDSP_Length k) {
    for (vDSP_Length row=0;row<m;++row) {
        double *output=c+(vDSP_Stride)(row*n)*ic;
        for (vDSP_Length column=0;column<n;++column)ELEMENT(output,column,ic)=0;
        for (vDSP_Length term=0;term<k;++term) {
            double factor=ELEMENT(a,row*k+term,ia);
            const double *right=b+(vDSP_Stride)(term*n)*ib;
            if (ib==1 && ic==1) {
                for (vDSP_Length column=0;column<n;++column)output[column]+=factor*right[column];
            } else {
                for (vDSP_Length column=0;column<n;++column)ELEMENT(output,column,ic)+=factor*ELEMENT(right,column,ib);
            }
        }
    }
}

void vDSP_mtransD(const double *a,vDSP_Stride ia,double *c,vDSP_Stride ic,
                  vDSP_Length outputRows,vDSP_Length outputColumns) {
    for (vDSP_Length row=0;row<outputRows;++row)
        for (vDSP_Length column=0;column<outputColumns;++column)
            ELEMENT(c,row*outputColumns+column,ic)=ELEMENT(a,column*outputRows+row,ia);
}

void vDSP_imgfirD(const double *image,vDSP_Length rows,vDSP_Length columns,const double *kernel,
                  double *out,vDSP_Length kernelRows,vDSP_Length kernelColumns) {
    if (!(kernelRows&1) || !(kernelColumns&1)) return;
    const vDSP_Length ry=kernelRows/2,rx=kernelColumns/2;
    for (vDSP_Length y=0;y<rows;++y) {
        for (vDSP_Length x=0;x<columns;++x) {
            double sum=0;
            if (y>=ry && rows-y>ry && x>=rx && columns-x>rx) {
                const double *sample=image+(y-ry)*columns+x-rx;
                for (vDSP_Length ky=0;ky<kernelRows;++ky)
                    for (vDSP_Length kx=0;kx<kernelColumns;++kx)
                        sum+=sample[ky*columns+kx]*kernel[ky*kernelColumns+kx];
            }
            out[y*columns+x]=sum;
        }
    }
}

/* Extend the existing solution by one row/column while updating the prediction
 * coefficients. The Schur complement may be negative for an indefinite system. */
void vDSP_wiener(vDSP_Length n,const float *diagonal,const float *rhs,
                 float *output,float *performance,int flags,int *error) {
    (void)flags;
    *error=0;
    if (!n) return;
    double local[128];
    if (n>INT_MAX || n>SIZE_MAX/(2*sizeof(double))) { *error=1;return; }
    double *work=n<=sizeof(local)/(2*sizeof(*local))?local:malloc(2*n*sizeof(*work));
    if (!work) { *error=1;return; }
    double *prediction=work,*solution=work+n,variance=diagonal[0];
    if (!variance || !isfinite(variance)) { *error=1;goto finish; }
    solution[0]=output[0]=(float)(rhs[0]/variance);
    performance[0]=(float)variance;
    for (vDSP_Length i=1;i<n;++i) {
        double correlation=diagonal[i],residual=rhs[i];
        for (vDSP_Length j=0;j<i;++j) {
            residual-=diagonal[i-j]*solution[j];
            if (j+1<i)correlation+=diagonal[i-1-j]*prediction[j];
        }
        double reflection=-correlation/variance;
        variance*=1-reflection*reflection;
        if (!variance || !isfinite(variance)) { *error=(int)(i+1);break; }
        for (vDSP_Length j=0;j<i/2;++j) {
            const vDSP_Length k=i-2-j;
            const double left=prediction[j],right=prediction[k];
            prediction[j]=left+reflection*right;
            prediction[k]=right+reflection*left;
        }
        prediction[i-1]=reflection;
        const double next=residual/variance;
        for (vDSP_Length j=0;j<i;++j) {
            solution[j]+=next*prediction[i-1-j];
            output[j]=(float)solution[j];
        }
        solution[i]=next;output[i]=(float)next;
        performance[i]=(float)variance;
    }
finish:
    if (work!=local)free(work);
}
