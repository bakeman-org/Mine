/* SPDX-License-Identifier: MIT -- independent iterative radix-2 Cooley-Tukey.
 * Public split-complex/real packing and scaling are specified by Apple's public
 * "Understanding data packing for Fourier transforms". No Apple FFT code.
 * Setups own immutable twiddles, and concurrent calls have independent scratch.
 */
#include <Accelerate/Accelerate.h>
#include <stdlib.h>
#include <math.h>
#include <stdio.h>
#define PI 3.141592653589793238462643383279502884
struct mine_fft_setup { vDSP_Length log2,n; double *cosine,*sine; };
FFTSetup vDSP_create_fftsetup(vDSP_Length log2,FFTRadix radix){
 if(radix!=kFFTRadix2||log2>=sizeof(size_t)*8-1)return NULL;
 size_t n=(size_t)1<<log2;if(n>SIZE_MAX/sizeof(double))return NULL;
 FFTSetup s=calloc(1,sizeof(*s));if(!s)return NULL;s->n=n;s->log2=log2;
 s->cosine=malloc(n*sizeof(double));if(!s->cosine){free(s);return NULL;}
 s->sine=s->cosine+n/2;
 for(size_t i=0;i<n/2;i++){double t=2*PI*(double)i/(double)n;s->cosine[i]=cos(t);s->sine[i]=sin(t);}
 return s;
}
FFTSetupD vDSP_create_fftsetupD(vDSP_Length n,FFTRadix r){return vDSP_create_fftsetup(n,r);}
void vDSP_destroy_fftsetup(FFTSetup s){if(s){free(s->cosine);free(s);}}
void vDSP_destroy_fftsetupD(FFTSetupD s){vDSP_destroy_fftsetup(s);}
static void fail(void){fputs("Mine Accelerate: invalid FFT parameters or scratch allocation failure\n",stderr);abort();}
static size_t transformSize(FFTSetup s,vDSP_Length log2,int direction,int real){
 if(!s||log2>s->log2||log2>=sizeof(size_t)*8-1||(real&&log2<1)||(direction!=-1&&direction!=1))fail();
 return (size_t)1<<log2;
}
static double *scratch(size_t n){
 if(n>SIZE_MAX/(2*sizeof(double)))fail();double*p=malloc(2*n*sizeof(double));if(!p)fail();return p;
}
#define DEFINE_TRANSFORM(name,T) \
static void name(FFTSetup s,T *r,T *im,size_t n,int direction){ \
 for(size_t i=1,j=0;i<n;i++){ \
  size_t bit=n>>1;for(;j&bit;bit>>=1)j^=bit;j^=bit; \
  if(i<j){T t=r[i];r[i]=r[j];r[j]=t;t=im[i];im[i]=im[j];im[j]=t;} \
 } \
 for(size_t length=2;length<=n;length<<=1){ \
  size_t half=length/2,step=s->n/length; \
  for(size_t start=0;start<n;start+=length)for(size_t j=0;j<half;j++){ \
   T wr=(T)s->cosine[j*step],wi=(T)(-direction*s->sine[j*step]);size_t a=start+j,b=a+half; \
   T tr=wr*r[b]-wi*im[b],ti=wr*im[b]+wi*r[b],ar=r[a],ai=im[a]; \
   r[a]=ar+tr;im[a]=ai+ti;r[b]=ar-tr;im[b]=ai-ti; \
  } \
  if(length==n)break; \
 } \
}
DEFINE_TRANSFORM(transformFloat,float)
DEFINE_TRANSFORM(transformDouble,double)
#undef DEFINE_TRANSFORM
#define AT(p,i,s) ((p)[(vDSP_Stride)(i)*(s)])
#define TRANSFORMS(suffix,T,Split,transform) \
void vDSP_fft_zop##suffix(FFTSetup s,const Split*a,vDSP_Stride ia,const Split*c,vDSP_Stride ic,vDSP_Length log2,FFTDirection dir){ \
 size_t n=transformSize(s,log2,dir,0);double*r=scratch(n),*im=r+n; \
 for(size_t i=0;i<n;i++){r[i]=AT(a->realp,i,ia);im[i]=AT(a->imagp,i,ia);} \
 transformDouble(s,r,im,n,dir);for(size_t i=0;i<n;i++){AT(c->realp,i,ic)=(T)r[i];AT(c->imagp,i,ic)=(T)im[i];}free(r); } \
void vDSP_fft_zopt##suffix(FFTSetup s,const Split*a,vDSP_Stride ia,const Split*c,vDSP_Stride ic, \
                           const Split *buffer,vDSP_Length log2,FFTDirection dir){ \
 size_t n=transformSize(s,log2,dir,0); \
 if(ic==1 && (a->realp!=c->imagp && a->imagp!=c->realp) && \
    ((a->realp!=c->realp && a->imagp!=c->imagp) || \
     (ia==1 && a->realp==c->realp && a->imagp==c->imagp))){ \
  if(a->realp!=c->realp)for(size_t i=0;i<n;++i){c->realp[i]=AT(a->realp,i,ia);c->imagp[i]=AT(a->imagp,i,ia);} \
  transform(s,c->realp,c->imagp,n,dir);return; \
 } \
 if(buffer && buffer->realp && buffer->imagp && n<=16384/sizeof(T)){ \
  for(size_t i=0;i<n;++i){buffer->realp[i]=AT(a->realp,i,ia);buffer->imagp[i]=AT(a->imagp,i,ia);} \
  transform(s,buffer->realp,buffer->imagp,n,dir); \
  for(size_t i=0;i<n;++i){AT(c->realp,i,ic)=buffer->realp[i];AT(c->imagp,i,ic)=buffer->imagp[i];} \
 }else vDSP_fft_zop##suffix(s,a,ia,c,ic,log2,dir); } \
void vDSP_fft_zip##suffix(FFTSetup s,const Split*c,vDSP_Stride ic,vDSP_Length n,FFTDirection dir){ \
 vDSP_fft_zopt##suffix(s,c,ic,c,ic,NULL,n,dir); } \
void vDSP_fft_zipt##suffix(FFTSetup s,const Split*c,vDSP_Stride ic,const Split*buffer,vDSP_Length n,FFTDirection dir){ \
 vDSP_fft_zopt##suffix(s,c,ic,c,ic,buffer,n,dir); } \
void vDSP_fft_zrop##suffix(FFTSetup s,const Split*a,vDSP_Stride ia,const Split*c,vDSP_Stride ic,vDSP_Length log2,FFTDirection dir){ \
 size_t n=transformSize(s,log2,dir,1),half=n/2;double*r=scratch(n),*im=r+n; \
 if(dir==kFFTDirection_Forward){ \
  for(size_t i=0;i<half;i++){r[2*i]=AT(a->realp,i,ia);r[2*i+1]=AT(a->imagp,i,ia);}for(size_t i=0;i<n;i++)im[i]=0; \
  transformDouble(s,r,im,n,kFFTDirection_Forward);AT(c->realp,0,ic)=(T)(2*r[0]);AT(c->imagp,0,ic)=(T)(2*r[half]); \
  for(size_t i=1;i<half;i++){AT(c->realp,i,ic)=(T)(2*r[i]);AT(c->imagp,i,ic)=(T)(2*im[i]);} \
 }else{ \
  r[0]=AT(a->realp,0,ia);im[0]=0;r[half]=AT(a->imagp,0,ia);im[half]=0; \
  for(size_t i=1;i<half;i++){r[i]=AT(a->realp,i,ia);im[i]=AT(a->imagp,i,ia);r[n-i]=r[i];im[n-i]=-im[i];} \
  transformDouble(s,r,im,n,kFFTDirection_Inverse);for(size_t i=0;i<half;i++){AT(c->realp,i,ic)=(T)r[2*i];AT(c->imagp,i,ic)=(T)r[2*i+1];} \
 }free(r); } \
void vDSP_fft_zrip##suffix(FFTSetup s,const Split*c,vDSP_Stride ic,vDSP_Length n,FFTDirection dir){ \
 vDSP_fft_zrop##suffix(s,c,ic,c,ic,n,dir); }
TRANSFORMS(,float,DSPSplitComplex,transformFloat)
TRANSFORMS(D,double,DSPDoubleSplitComplex,transformDouble)
#undef TRANSFORMS

/* An N-point real FFT starts with an N/2-point complex FFT of the even and
 * odd samples. The caller's split temporary buffer holds that smaller FFT. */
#define REAL_TEMP_TRANSFORM(suffix,T,Split,transform) \
void vDSP_fft_zript##suffix(FFTSetup s,const Split*c,vDSP_Stride ic,const Split*buffer, \
                            vDSP_Length log2,FFTDirection dir) { \
 size_t n=transformSize(s,log2,dir,1),half=n/2,step=s->n/n; \
 if(!buffer || !buffer->realp || !buffer->imagp){vDSP_fft_zrip##suffix(s,c,ic,log2,dir);return;} \
 T *r=buffer->realp,*im=buffer->imagp; \
 if(dir==kFFTDirection_Forward){ \
  for(size_t i=0;i<half;++i){r[i]=AT(c->realp,i,ic);im[i]=AT(c->imagp,i,ic);} \
  transform(s,r,im,half,dir); \
  AT(c->realp,0,ic)=2*(r[0]+im[0]);AT(c->imagp,0,ic)=2*(r[0]-im[0]); \
  for(size_t k=1;k<half;++k){ \
   size_t mirror=half-k;T sumR=r[k]+r[mirror],sumI=im[k]-im[mirror]; \
   T diffR=r[k]-r[mirror],diffI=im[k]+im[mirror]; \
   T wr=(T)s->cosine[k*step],wi=(T)s->sine[k*step]; \
   AT(c->realp,k,ic)=sumR+wr*diffI-wi*diffR; \
   AT(c->imagp,k,ic)=sumI-wr*diffR-wi*diffI; \
  } \
 }else{ \
  T dc=AT(c->realp,0,ic),nyquist=AT(c->imagp,0,ic);r[0]=dc+nyquist;im[0]=dc-nyquist; \
  for(size_t k=1;k<half;++k){ \
   size_t mirror=half-k;T xr=AT(c->realp,k,ic),xi=AT(c->imagp,k,ic); \
   T yr=AT(c->realp,mirror,ic),yi=AT(c->imagp,mirror,ic); \
   T wr=(T)s->cosine[k*step],wi=(T)s->sine[k*step]; \
   r[k]=xr+yr-wi*(xr-yr)-wr*(xi+yi); \
   im[k]=xi-yi+wr*(xr-yr)-wi*(xi+yi); \
  } \
  transform(s,r,im,half,dir); \
  for(size_t i=0;i<half;++i){AT(c->realp,i,ic)=r[i];AT(c->imagp,i,ic)=im[i];} \
 } \
}
REAL_TEMP_TRANSFORM(,float,DSPSplitComplex,transformFloat)
REAL_TEMP_TRANSFORM(D,double,DSPDoubleSplitComplex,transformDouble)
#undef REAL_TEMP_TRANSFORM
