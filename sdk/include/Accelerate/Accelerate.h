/* SPDX-License-Identifier: MIT
 * Independently declared public Accelerate subset. Implementation is Mine,
 * not an Apple numerical library. See evidence/public-contracts/sources.json.
 */
#ifndef MINE_ACCELERATE_H
#define MINE_ACCELERATE_H
#include <Accelerate/BNNS.h>
#include <stddef.h>
#include <stdint.h>
#include <Accelerate/vImage.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef int __CLPK_integer;
typedef float __CLPK_real;
typedef double __CLPK_doublereal;
typedef struct { float r, i; } __CLPK_complex;
typedef struct { double r, i; } __CLPK_doublecomplex;
#if defined(ACCELERATE_NEW_LAPACK) && ACCELERATE_NEW_LAPACK && \
    defined(ACCELERATE_LAPACK_ILP64) && ACCELERATE_LAPACK_ILP64 && !defined(MINE_ACCELERATE_IMPLEMENTATION)
#define MINE_ACCELERATE_ILP64 1
#endif
#ifdef MINE_ACCELERATE_ILP64
typedef int64_t __LAPACK_int;
void dgesvd_(const char *,const char *,const __LAPACK_int *,const __LAPACK_int *,double *,
             const __LAPACK_int *,double *,double *,const __LAPACK_int *,double *,
             const __LAPACK_int *,double *,const __LAPACK_int *,__LAPACK_int *)
    __asm("_dgesvd$NEWLAPACK$ILP64");
void dgeev_(const char *,const char *,const __LAPACK_int *,double *,const __LAPACK_int *,
            double *,double *,double *,const __LAPACK_int *,double *,const __LAPACK_int *,
            double *,const __LAPACK_int *,__LAPACK_int *) __asm("_dgeev$NEWLAPACK$ILP64");
void dgetrf_(const __LAPACK_int *,const __LAPACK_int *,double *,const __LAPACK_int *,
             __LAPACK_int *,__LAPACK_int *) __asm("_dgetrf$NEWLAPACK$ILP64");
void dgetri_(const __LAPACK_int *,double *,const __LAPACK_int *,const __LAPACK_int *,
             double *,const __LAPACK_int *,__LAPACK_int *) __asm("_dgetri$NEWLAPACK$ILP64");
void dgesv_(const __LAPACK_int *,const __LAPACK_int *,double *,const __LAPACK_int *,
            __LAPACK_int *,double *,const __LAPACK_int *,__LAPACK_int *) __asm("_dgesv$NEWLAPACK$ILP64");
void dgetrs_(const char *,const __LAPACK_int *,const __LAPACK_int *,const double *,const __LAPACK_int *,
             const __LAPACK_int *,double *,const __LAPACK_int *,__LAPACK_int *) __asm("_dgetrs$NEWLAPACK$ILP64");
void dsysv_(const char *,const __LAPACK_int *,const __LAPACK_int *,double *,const __LAPACK_int *,
            __LAPACK_int *,double *,const __LAPACK_int *,double *,const __LAPACK_int *,__LAPACK_int *)
    __asm("_dsysv$NEWLAPACK$ILP64");
void zcgesv_(const __LAPACK_int *,const __LAPACK_int *,__CLPK_doublecomplex *,const __LAPACK_int *,
             __LAPACK_int *,const __CLPK_doublecomplex *,const __LAPACK_int *,__CLPK_doublecomplex *,
             const __LAPACK_int *,__CLPK_doublecomplex *,__CLPK_complex *,double *,__LAPACK_int *,__LAPACK_int *)
    __asm("_zcgesv$NEWLAPACK$ILP64");
#else
typedef int __LAPACK_int;
int dgesvd_(char *jobu, char *jobvt, int *m, int *n, double *a, int *lda,
            double *s, double *u, int *ldu, double *vt, int *ldvt, double *work, int *lwork, int *info);
int dgetrf_(int *m, int *n, double *a, int *lda, int *ipiv, int *info);
int dgetri_(int *n, double *a, int *lda, int *ipiv, double *work, int *lwork, int *info);
int dgeev_(char *, char *, int *, double *, int *, double *, double *, double *, int *, double *, int *, double *, int *, int *);
void dgesv_(const int *,const int *,double *,const int *,int *,double *,const int *,int *);
void dgetrs_(const char *,const int *,const int *,const double *,const int *,const int *,double *,const int *,int *);
void dsysv_(const char *,const int *,const int *,double *,const int *,int *,double *,const int *,double *,const int *,int *);
#endif
int sgesvd_(char *jobu, char *jobvt, int *m, int *n, float *a, int *lda,
            float *s, float *u, int *ldu, float *vt, int *ldvt, float *work, int *lwork, int *info);
int sgetrf_(int *m, int *n, float *a, int *lda, int *ipiv, int *info);
int sgetri_(int *n, float *a, int *lda, int *ipiv, float *work, int *lwork, int *info);
void sgesv_(const int *,const int *,float *,const int *,int *,float *,const int *,int *);
int spotrf_(char *,int *,float *,int *,int *);int dpotrf_(char *,int *,double *,int *,int *);
int sposv_(char *,int *,int *,float *,int *,float *,int *,int *);
int dposv_(char *,int *,int *,double *,int *,double *,int *,int *);
int sgeqrf_(int *,int *,float *,int *,float *,float *,int *,int *);
int dgeqrf_(int *,int *,double *,int *,double *,double *,int *,int *);
int zgetrf_(int *, int *, __CLPK_doublecomplex *, int *, int *, int *);
int zgetri_(int *, __CLPK_doublecomplex *, int *, int *, __CLPK_doublecomplex *, int *, int *);
int sgesdd_(char *, int *, int *, float *, int *, float *, float *, int *, float *, int *, float *, int *, int *, int *);
int dgesdd_(char *, int *, int *, double *, int *, double *, double *, int *, double *, int *, double *, int *, int *, int *);
int ssyevd_(char *jobz,char *uplo,int *n,float *a,int *lda,float *w,float *work,int *lwork,int *iwork,int *liwork,int *info);
int dsyevd_(char *jobz,char *uplo,int *n,double *a,int *lda,double *w,double *work,int *lwork,int *iwork,int *liwork,int *info);
int sgels_(char *trans, int *m, int *n, int *nrhs, float *a, int *lda, float *b, int *ldb,
           float *work, int *lwork, int *info);
int dgels_(char *trans, int *m, int *n, int *nrhs, double *a, int *lda, double *b, int *ldb,
           double *work, int *lwork, int *info);

typedef unsigned long vDSP_Length;
typedef long vDSP_Stride;
typedef int FFTDirection, FFTRadix;
enum { kFFTDirection_Forward=1, kFFTDirection_Inverse=-1, kFFTRadix2=0 };
enum { vDSP_HANN_DENORM=0, vDSP_HALF_WINDOW=1, vDSP_HANN_NORM=2 };
typedef struct { float real,imag; } DSPComplex;
typedef struct { double real,imag; } DSPDoubleComplex;
typedef struct { float *realp,*imagp; } DSPSplitComplex;
typedef struct { double *realp,*imagp; } DSPDoubleSplitComplex;
typedef struct mine_fft_setup *FFTSetup;
typedef struct mine_fft_setup *FFTSetupD;
FFTSetup vDSP_create_fftsetup(vDSP_Length,FFTRadix);
FFTSetupD vDSP_create_fftsetupD(vDSP_Length,FFTRadix);
void vDSP_destroy_fftsetup(FFTSetup);
void vDSP_destroy_fftsetupD(FFTSetupD);
void vDSP_fft_zip(FFTSetup,const DSPSplitComplex*,vDSP_Stride,vDSP_Length,FFTDirection);
void vDSP_fft_zipD(FFTSetupD,const DSPDoubleSplitComplex*,vDSP_Stride,vDSP_Length,FFTDirection);
void vDSP_fft_zipt(FFTSetup,const DSPSplitComplex*,vDSP_Stride,const DSPSplitComplex*,vDSP_Length,FFTDirection);
void vDSP_fft_ziptD(FFTSetupD,const DSPDoubleSplitComplex*,vDSP_Stride,const DSPDoubleSplitComplex*,vDSP_Length,FFTDirection);
void vDSP_fft_zop(FFTSetup,const DSPSplitComplex*,vDSP_Stride,const DSPSplitComplex*,vDSP_Stride,vDSP_Length,FFTDirection);
void vDSP_fft_zopD(FFTSetupD,const DSPDoubleSplitComplex*,vDSP_Stride,const DSPDoubleSplitComplex*,vDSP_Stride,vDSP_Length,FFTDirection);
void vDSP_fft_zopt(FFTSetup,const DSPSplitComplex*,vDSP_Stride,const DSPSplitComplex*,vDSP_Stride,const DSPSplitComplex*,vDSP_Length,FFTDirection);
void vDSP_fft_zoptD(FFTSetupD,const DSPDoubleSplitComplex*,vDSP_Stride,const DSPDoubleSplitComplex*,vDSP_Stride,const DSPDoubleSplitComplex*,vDSP_Length,FFTDirection);
void vDSP_fft_zrip(FFTSetup,const DSPSplitComplex*,vDSP_Stride,vDSP_Length,FFTDirection);
void vDSP_fft_zripD(FFTSetupD,const DSPDoubleSplitComplex*,vDSP_Stride,vDSP_Length,FFTDirection);
void vDSP_fft_zript(FFTSetup,const DSPSplitComplex*,vDSP_Stride,const DSPSplitComplex*,vDSP_Length,FFTDirection);
void vDSP_fft_zriptD(FFTSetupD,const DSPDoubleSplitComplex*,vDSP_Stride,const DSPDoubleSplitComplex*,vDSP_Length,FFTDirection);
void vDSP_fft_zrop(FFTSetup,const DSPSplitComplex*,vDSP_Stride,const DSPSplitComplex*,vDSP_Stride,vDSP_Length,FFTDirection);
void vDSP_fft_zropD(FFTSetupD,const DSPDoubleSplitComplex*,vDSP_Stride,const DSPDoubleSplitComplex*,vDSP_Stride,vDSP_Length,FFTDirection);
void vDSP_ctoz(const DSPComplex*,vDSP_Stride,const DSPSplitComplex*,vDSP_Stride,vDSP_Length);
void vDSP_ctozD(const DSPDoubleComplex*,vDSP_Stride,const DSPDoubleSplitComplex*,vDSP_Stride,vDSP_Length);
void vDSP_ztoc(const DSPSplitComplex*,vDSP_Stride,DSPComplex*,vDSP_Stride,vDSP_Length);
void vDSP_ztocD(const DSPDoubleSplitComplex*,vDSP_Stride,DSPDoubleComplex*,vDSP_Stride,vDSP_Length);
void vDSP_zvmags(const DSPSplitComplex*,vDSP_Stride,float*,vDSP_Stride,vDSP_Length);
void vDSP_zvabs(const DSPSplitComplex*,vDSP_Stride,float*,vDSP_Stride,vDSP_Length);
void vDSP_zvabsD(const DSPDoubleSplitComplex*,vDSP_Stride,double*,vDSP_Stride,vDSP_Length);
void vDSP_zvcmul(const DSPSplitComplex*,vDSP_Stride,const DSPSplitComplex*,vDSP_Stride,const DSPSplitComplex*,vDSP_Stride,vDSP_Length);
void vDSP_vadd(const float*,vDSP_Stride,const float*,vDSP_Stride,float*,vDSP_Stride,vDSP_Length);
void vDSP_conv(const float *signal, vDSP_Stride signalStride, const float *filter, vDSP_Stride filterStride,
               float *output, vDSP_Stride outputStride, vDSP_Length outputLength, vDSP_Length filterLength);
void vDSP_vsub(const float*,vDSP_Stride,const float*,vDSP_Stride,float*,vDSP_Stride,vDSP_Length);
void vDSP_vmul(const float*,vDSP_Stride,const float*,vDSP_Stride,float*,vDSP_Stride,vDSP_Length);
void vDSP_vmulD(const double*,vDSP_Stride,const double*,vDSP_Stride,double*,vDSP_Stride,vDSP_Length);
void vDSP_vdiv(const float*,vDSP_Stride,const float*,vDSP_Stride,float*,vDSP_Stride,vDSP_Length);
void vDSP_vdist(const float*,vDSP_Stride,const float*,vDSP_Stride,float*,vDSP_Stride,vDSP_Length);
void vDSP_vasm(const float*,vDSP_Stride,const float*,vDSP_Stride,const float*,float*,vDSP_Stride,vDSP_Length);
void vDSP_vclr(float*,vDSP_Stride,vDSP_Length);
void vDSP_vclrD(double*,vDSP_Stride,vDSP_Length);
void vDSP_vfill(const float*,float*,vDSP_Stride,vDSP_Length);
void vDSP_vsq(const float*,vDSP_Stride,float*,vDSP_Stride,vDSP_Length);
void vDSP_vswap(float*,vDSP_Stride,float*,vDSP_Stride,vDSP_Length);
void vDSP_vswapD(double*,vDSP_Stride,double*,vDSP_Stride,vDSP_Length);
void vDSP_vsadd(const float*,vDSP_Stride,const float*,float*,vDSP_Stride,vDSP_Length);
void vDSP_vsma(const float*,vDSP_Stride,const float*,const float*,vDSP_Stride,float*,vDSP_Stride,vDSP_Length);
void vDSP_vsmul(const float*,vDSP_Stride,const float*,float*,vDSP_Stride,vDSP_Length);
void vDSP_vsmulD(const double*,vDSP_Stride,const double*,double*,vDSP_Stride,vDSP_Length);
void vDSP_vspdp(const float*,vDSP_Stride,double*,vDSP_Stride,vDSP_Length);
void vDSP_vflt8(const char*,vDSP_Stride,float*,vDSP_Stride,vDSP_Length);
void vDSP_vclip(const float*,vDSP_Stride,const float*,const float*,float*,vDSP_Stride,vDSP_Length);
void vDSP_blkman_window(float *,vDSP_Length,int);
void vDSP_hamm_window(float *,vDSP_Length,int);
void vDSP_hann_window(float *,vDSP_Length,int);
void vDSP_imgfirD(const double *,vDSP_Length,vDSP_Length,const double *,double *,vDSP_Length,vDSP_Length);
void vDSP_mmov(const float *,float *,vDSP_Length,vDSP_Length,vDSP_Length,vDSP_Length);
void vDSP_mmovD(const double *,double *,vDSP_Length,vDSP_Length,vDSP_Length,vDSP_Length);
void vDSP_mmulD(const double *,vDSP_Stride,const double *,vDSP_Stride,double *,vDSP_Stride,
                vDSP_Length,vDSP_Length,vDSP_Length);
void vDSP_mtransD(const double *,vDSP_Stride,double *,vDSP_Stride,vDSP_Length,vDSP_Length);
void vDSP_distancesq(const float *,vDSP_Stride,const float *,vDSP_Stride,float *,vDSP_Length);
void vDSP_dotpr(const float *,vDSP_Stride,const float *,vDSP_Stride,float *,vDSP_Length);
void vDSP_dotprD(const double *,vDSP_Stride,const double *,vDSP_Stride,double *,vDSP_Length);
void vDSP_meanv(const float *,vDSP_Stride,float *,vDSP_Length);
void vDSP_meanvD(const double *,vDSP_Stride,double *,vDSP_Length);
void vDSP_maxvD(const double *,vDSP_Stride,double *,vDSP_Length);
void vDSP_minvD(const double *,vDSP_Stride,double *,vDSP_Length);
void vDSP_maxviD(const double *,vDSP_Stride,double *,vDSP_Length *,vDSP_Length);
void vDSP_minvi(const float *,vDSP_Stride,float *,vDSP_Length *,vDSP_Length);
void vDSP_minviD(const double *,vDSP_Stride,double *,vDSP_Length *,vDSP_Length);
void vDSP_minmgvi(const float *,vDSP_Stride,float *,vDSP_Length *,vDSP_Length);
void vDSP_svemg(const float *,vDSP_Stride,float *,vDSP_Length);
void vDSP_polar(const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length);
void vDSP_rect(const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length);
void vDSP_svdiv(const float *,const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length);
void vDSP_vabs(const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length);
void vDSP_vaddD(const double *,vDSP_Stride,const double *,vDSP_Stride,double *,vDSP_Stride,vDSP_Length);
void vDSP_vclipc(const float *,vDSP_Stride,const float *,const float *,float *,vDSP_Stride,vDSP_Length,vDSP_Length *,vDSP_Length *);
void vDSP_vdbcon(const float *,vDSP_Stride,const float *,float *,vDSP_Stride,vDSP_Length,unsigned int);
void vDSP_vdivD(const double *,vDSP_Stride,const double *,vDSP_Stride,double *,vDSP_Stride,vDSP_Length);
void vDSP_vfillD(const double *,double *,vDSP_Stride,vDSP_Length);
void vDSP_vfix16(const float *,vDSP_Stride,short *,vDSP_Stride,vDSP_Length);
void vDSP_vfix32(const float *,vDSP_Stride,int *,vDSP_Stride,vDSP_Length);
void vDSP_vfixr16(const float *,vDSP_Stride,short *,vDSP_Stride,vDSP_Length);
void vDSP_vfixr32(const float *,vDSP_Stride,int *,vDSP_Stride,vDSP_Length);
void vDSP_vflt16(const short *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length);
void vDSP_vfrac(const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length);
void vDSP_vgen(const float *,const float *,float *,vDSP_Stride,vDSP_Length);
void vDSP_vgenp(const float *,vDSP_Stride,const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length,vDSP_Length);
void vDSP_vlim(const float *,vDSP_Stride,const float *,const float *,float *,vDSP_Stride,vDSP_Length);
void vDSP_vlint(const float *,const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length,vDSP_Length);
void vDSP_vma(const float *,vDSP_Stride,const float *,vDSP_Stride,const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length);
void vDSP_vmax(const float *,vDSP_Stride,const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length);
void vDSP_vmaxmg(const float *,vDSP_Stride,const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length);
void vDSP_vmin(const float *,vDSP_Stride,const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length);
void vDSP_vneg(const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length);
void vDSP_vnegD(const double *,vDSP_Stride,double *,vDSP_Stride,vDSP_Length);
void vDSP_vpoly(const float *,vDSP_Stride,const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length,vDSP_Length);
void vDSP_vpythg(const float *,vDSP_Stride,const float *,vDSP_Stride,const float *,vDSP_Stride,
                 const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length);
void vDSP_vrvrs(float *,vDSP_Stride,vDSP_Length);
void vDSP_vqint(const float *,const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length,vDSP_Length);
void vDSP_vramp(const float *,const float *,float *,vDSP_Stride,vDSP_Length);
void vDSP_vrampmul2(const float *,const float *,vDSP_Stride,float *,const float *,float *,float *,vDSP_Stride,vDSP_Length);
void vDSP_vrampmuladd(const float *,vDSP_Stride,float *,const float *,float *,vDSP_Stride,vDSP_Length);
void vDSP_vsaddD(const double *,vDSP_Stride,const double *,double *,vDSP_Stride,vDSP_Length);
void vDSP_vsdivD(const double *,vDSP_Stride,const double *,double *,vDSP_Stride,vDSP_Length);
void vDSP_vsmsa(const float *,vDSP_Stride,const float *,const float *,float *,vDSP_Stride,vDSP_Length);
void vDSP_vsmsma(const float *,vDSP_Stride,const float *,const float *,vDSP_Stride,const float *,
                 float *,vDSP_Stride,vDSP_Length);
void vDSP_vsort(float *,vDSP_Length,int);
void vDSP_vsortD(double *,vDSP_Length,int);
void vDSP_vsorti(const float *,vDSP_Length *,vDSP_Length *,vDSP_Length,int);
void vDSP_vsqD(const double *,vDSP_Stride,double *,vDSP_Stride,vDSP_Length);
void vDSP_vsubD(const double *,vDSP_Stride,const double *,vDSP_Stride,double *,vDSP_Stride,vDSP_Length);
void vDSP_vswmax(const float *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length,vDSP_Length);
void vDSP_vtabi(const float *,vDSP_Stride,const float *,const float *,const float *,vDSP_Length,float *,vDSP_Stride,vDSP_Length);
void vDSP_vthr(const float *,vDSP_Stride,const float *,float *,vDSP_Stride,vDSP_Length);
void vDSP_vthres(const float *,vDSP_Stride,const float *,float *,vDSP_Stride,vDSP_Length);
void vDSP_wiener(vDSP_Length,const float *,const float *,float *,float *,int,int *);
void vDSP_zrvmul(const DSPSplitComplex *,vDSP_Stride,const float *,vDSP_Stride,const DSPSplitComplex *,
                 vDSP_Stride,vDSP_Length);
void vDSP_zvadd(const DSPSplitComplex *,vDSP_Stride,const DSPSplitComplex *,vDSP_Stride,
                const DSPSplitComplex *,vDSP_Stride,vDSP_Length);
void vDSP_zvcma(const DSPSplitComplex *,vDSP_Stride,const DSPSplitComplex *,vDSP_Stride,
                const DSPSplitComplex *,vDSP_Stride,const DSPSplitComplex *,vDSP_Stride,vDSP_Length);
void vDSP_zvmul(const DSPSplitComplex *,vDSP_Stride,const DSPSplitComplex *,vDSP_Stride,
                const DSPSplitComplex *,vDSP_Stride,vDSP_Length,int);
void vDSP_zvphas(const DSPSplitComplex *,vDSP_Stride,float *,vDSP_Stride,vDSP_Length);
void vDSP_zvsma(const DSPSplitComplex *,vDSP_Stride,const DSPSplitComplex *,const DSPSplitComplex *,
                vDSP_Stride,const DSPSplitComplex *,vDSP_Stride,vDSP_Length);
void vDSP_zvzsml(const DSPSplitComplex *,vDSP_Stride,const DSPSplitComplex *,
                 const DSPSplitComplex *,vDSP_Stride,vDSP_Length);
void vDSP_vrampmul(const float*,vDSP_Stride,float*,const float*,float*,vDSP_Stride,vDSP_Length);
void vDSP_svesq(const float*,vDSP_Stride,float*,vDSP_Length);
void vDSP_sve(const float*,vDSP_Stride,float*,vDSP_Length);
void vDSP_sveD(const double*,vDSP_Stride,double*,vDSP_Length);
void vDSP_rmsqv(const float*,vDSP_Stride,float*,vDSP_Length);
void vDSP_maxv(const float*,vDSP_Stride,float*,vDSP_Length);
void vDSP_minv(const float*,vDSP_Stride,float*,vDSP_Length);
void vDSP_maxvi(const float*,vDSP_Stride,float*,vDSP_Length*,vDSP_Length);
void vDSP_maxmgvi(const float*,vDSP_Stride,float*,vDSP_Length*,vDSP_Length);
void vDSP_maxmgv(const float*,vDSP_Stride,float*,vDSP_Length);
void vDSP_maxmgvD(const double*,vDSP_Stride,double*,vDSP_Length);
void vDSP_minmgv(const float*,vDSP_Stride,float*,vDSP_Length);
void vDSP_minmgvD(const double*,vDSP_Stride,double*,vDSP_Length);
void vDSP_deq22(const float*,vDSP_Stride,const float*,float*,vDSP_Stride,vDSP_Length);
void vDSP_deq22D(const double*,vDSP_Stride,const double*,double*,vDSP_Stride,vDSP_Length);
void vDSP_nzcros(const float*,vDSP_Stride,vDSP_Length,vDSP_Length*,vDSP_Length*,vDSP_Length);
void vvexpf(float*,const float*,const int*);
void vvpowf(float*,const float*,const float*,const int*);
void vvsqrt(double*,const double*,const int*);
void vvexp(double *,const double *,const int *);
void vvexp2f(float *,const float *,const int *);
void vvfloorf(float *,const float *,const int *);
void vvfmodf(float *,const float *,const float *,const int *);
void vvlog(double *,const double *,const int *);
void vvlog2f(float *,const float *,const int *);
void vvlogf(float *,const float *,const int *);
void vvsincosf(float *,float *,const float *,const int *);
void vvsqrtf(float *,const float *,const int *);
void cblas_saxpy(int,float,const float*,int,float*,int);
void cblas_scopy(int,const float*,int,float*,int);
enum CBLAS_ORDER { CblasRowMajor=101,CblasColMajor=102 };
enum CBLAS_TRANSPOSE { CblasNoTrans=111,CblasTrans=112,CblasConjTrans=113,CblasConjNoTrans=114 };
void cblas_sgemm(enum CBLAS_ORDER, enum CBLAS_TRANSPOSE, enum CBLAS_TRANSPOSE,
                 int, int, int, float, const float *, int, const float *, int, float, float *, int);
void cblas_dgemm(enum CBLAS_ORDER, enum CBLAS_TRANSPOSE, enum CBLAS_TRANSPOSE,
                 int, int, int, double, const double *, int, const double *, int, double, double *, int);
void cblas_cgemm(enum CBLAS_ORDER, enum CBLAS_TRANSPOSE, enum CBLAS_TRANSPOSE,
                 int, int, int, const void *, const void *, int, const void *, int, const void *, void *, int);
void cblas_zgemm(enum CBLAS_ORDER, enum CBLAS_TRANSPOSE, enum CBLAS_TRANSPOSE,
                 int, int, int, const void *, const void *, int, const void *, int, const void *, void *, int);
void cblas_dgemv(enum CBLAS_ORDER,enum CBLAS_TRANSPOSE,__LAPACK_int,__LAPACK_int,double,
                 const double *,__LAPACK_int,const double *,__LAPACK_int,double,double *,__LAPACK_int)
#ifdef MINE_ACCELERATE_ILP64
    __asm("_cblas_dgemv$NEWLAPACK$ILP64")
#endif
    ;
#undef MINE_ACCELERATE_ILP64
void cblas_sscal(int,float,float*,int);
void cblas_caxpy(int,const void*,const void*,int,void*,int);
void cblas_csscal(int,float,void*,int);
void cblas_cdotu_sub(int,const void*,int,const void*,int,void*);
void catlas_saxpby(int,float,const float*,int,float,float*,int);
#ifdef __cplusplus
}
#endif
#endif
