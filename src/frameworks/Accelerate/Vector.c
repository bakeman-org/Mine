/* SPDX-License-Identifier: MIT -- independent scalar/vector public arithmetic.
 * No Apple implementation or copied numerical source. Operations use signed
 * public element strides; ctoz/ztoc interleaved strides count scalar elements.
 */
#include <Accelerate/Accelerate.h>
#include <limits.h>
#include <math.h>
#include <stdlib.h>

#define AT(p,i,s) ((p)[(vDSP_Stride)(i)*(s)])
#define BINARY(fn,T,expr) \
void fn(const T*a,vDSP_Stride ia,const T*b,vDSP_Stride ib,T*c,vDSP_Stride ic,vDSP_Length n) { \
 for(vDSP_Length i=0;i<n;i++){T x=AT(a,i,ia),y=AT(b,i,ib);AT(c,i,ic)=(expr);} }
BINARY(vDSP_vadd,float,x+y)
BINARY(vDSP_vsub,float,y-x)
BINARY(vDSP_vmul,float,x*y)
BINARY(vDSP_vmulD,double,x*y)
BINARY(vDSP_vdiv,float,y/x)
BINARY(vDSP_vdist,float,sqrtf(x*x+y*y))
BINARY(vDSP_vaddD,double,x+y)
BINARY(vDSP_vdivD,double,y/x)
BINARY(vDSP_vsubD,double,y-x)
BINARY(vDSP_vmax,float,y<=x?x:y)
BINARY(vDSP_vmin,float,x<=y?x:y)
BINARY(vDSP_vmaxmg,float,fabsf(y)<=fabsf(x)?fabsf(x):fabsf(y))
void vDSP_vasm(const float*a,vDSP_Stride ia,const float*b,vDSP_Stride ib,const float*s,float*c,vDSP_Stride ic,vDSP_Length n){
 if(!n)return;float scalar=*s;for(vDSP_Length i=0;i<n;i++)AT(c,i,ic)=(AT(a,i,ia)+AT(b,i,ib))*scalar;
}
#define SCALAR(fn,T,expr) \
void fn(const T*a,vDSP_Stride ia,const T*s,T*c,vDSP_Stride ic,vDSP_Length n){ \
 if(!n)return;T scalar=*s;for(vDSP_Length i=0;i<n;i++){T x=AT(a,i,ia);AT(c,i,ic)=(expr);} }
SCALAR(vDSP_vsadd,float,x+scalar)
SCALAR(vDSP_vsmul,float,x*scalar)
SCALAR(vDSP_vsmulD,double,x*scalar)
SCALAR(vDSP_vsaddD,double,x+scalar)
SCALAR(vDSP_vsdivD,double,x/scalar)
SCALAR(vDSP_vthr,float,x>=scalar?x:scalar)
SCALAR(vDSP_vthres,float,x>=scalar?x:0)
void vDSP_svdiv(const float *numerator,const float *a,vDSP_Stride ia,float *c,vDSP_Stride ic,vDSP_Length n) {
    if (!n) return;
    const float scalar=*numerator;
    for (vDSP_Length i=0;i<n;++i)AT(c,i,ic)=scalar/AT(a,i,ia);
}
#define UNARY(name,T,expr) \
void name(const T *a,vDSP_Stride ia,T *c,vDSP_Stride ic,vDSP_Length n) { \
    for (vDSP_Length i=0;i<n;++i) { T x=AT(a,i,ia);AT(c,i,ic)=(expr); } \
}
UNARY(vDSP_vabs,float,fabsf(x))
UNARY(vDSP_vneg,float,-x)
UNARY(vDSP_vnegD,double,-x)
UNARY(vDSP_vfrac,float,x-truncf(x))
UNARY(vDSP_vsqD,double,x*x)
#undef UNARY
void vDSP_vclr(float*c,vDSP_Stride ic,vDSP_Length n){for(vDSP_Length i=0;i<n;i++)AT(c,i,ic)=0;}
void vDSP_vclrD(double*c,vDSP_Stride ic,vDSP_Length n){for(vDSP_Length i=0;i<n;i++)AT(c,i,ic)=0;}
void vDSP_vspdp(const float*a,vDSP_Stride ia,double*c,vDSP_Stride ic,vDSP_Length n){for(vDSP_Length i=0;i<n;i++)AT(c,i,ic)=AT(a,i,ia);}
void vDSP_vflt8(const char *input,vDSP_Stride inputStride,float *output,
                vDSP_Stride outputStride,vDSP_Length count) {
    for (vDSP_Length index=0;index<count;++index)
        AT(output,index,outputStride)=(signed char)AT(input,index,inputStride);
}
void vDSP_vclip(const float *input,vDSP_Stride inputStride,const float *low,const float *high,
                float *output,vDSP_Stride outputStride,vDSP_Length count) {
    if (!count) return;
    float minimum=*low,maximum=*high;
    for (vDSP_Length index=0;index<count;++index) {
        float value=AT(input,index,inputStride);
        AT(output,index,outputStride)=value<minimum ? minimum : value>maximum ? maximum : value;
    }
}
void vDSP_vclipc(const float *a,vDSP_Stride ia,const float *low,const float *high,
                 float *c,vDSP_Stride ic,vDSP_Length n,vDSP_Length *below,vDSP_Length *above) {
    vDSP_Length lowCount=0, highCount=0;
    if (n) {
        const float lower=*low,upper=*high;
        for (vDSP_Length i=0;i<n;++i) {
            float value=AT(a,i,ia);
            if (value<lower) {value=lower;++lowCount;}
            else if (value>upper) {value=upper;++highCount;}
            AT(c,i,ic)=value;
        }
    }
    *below=lowCount;*above=highCount;
}
void vDSP_vdbcon(const float *a,vDSP_Stride ia,const float *reference,
                 float *c,vDSP_Stride ic,vDSP_Length n,unsigned int amplitude) {
    if (!n) return;
    const float multiplier=amplitude?20.f:10.f, level=*reference;
    for (vDSP_Length i=0;i<n;++i)AT(c,i,ic)=multiplier*log10f(AT(a,i,ia)/level);
}
void vDSP_vlim(const float *a,vDSP_Stride ia,const float *threshold,const float *value,
               float *c,vDSP_Stride ic,vDSP_Length n) {
    if (!n) return;
    const float boundary=*threshold,fill=*value;
    for (vDSP_Length i=0;i<n;++i)AT(c,i,ic)=AT(a,i,ia)>=boundary?fill:-fill;
}
void vDSP_vfillD(const double *value,double *c,vDSP_Stride ic,vDSP_Length n) {
    if (!n) return;
    const double scalar=*value;
    for (vDSP_Length i=0;i<n;++i)AT(c,i,ic)=scalar;
}
static int quantizeSigned(double value,int minimum,int maximum) {
    if (isnan(value)) return 0;
    if (value<=minimum) return minimum;
    if (value>=maximum) return maximum;
    return (int)value;
}
#define QUANTIZE(name,T,minimum,maximum,convert) \
void name(const float *a,vDSP_Stride ia,T *c,vDSP_Stride ic,vDSP_Length n) { \
    for (vDSP_Length i=0;i<n;++i)AT(c,i,ic)=(T)quantizeSigned(convert(AT(a,i,ia)),minimum,maximum); \
}
#define IDENTITY(x) (x)
QUANTIZE(vDSP_vfix16,short,SHRT_MIN,SHRT_MAX,IDENTITY)
QUANTIZE(vDSP_vfix32,int,INT_MIN,INT_MAX,IDENTITY)
QUANTIZE(vDSP_vfixr16,short,SHRT_MIN,SHRT_MAX,roundf)
QUANTIZE(vDSP_vfixr32,int,INT_MIN,INT_MAX,roundf)
#undef IDENTITY
#undef QUANTIZE
void vDSP_vflt16(const short *a,vDSP_Stride ia,float *c,vDSP_Stride ic,vDSP_Length n) {
    for (vDSP_Length i=0;i<n;++i)AT(c,i,ic)=AT(a,i,ia);
}
void vDSP_vma(const float *a,vDSP_Stride ia,const float *b,vDSP_Stride ib,
              const float *c,vDSP_Stride ic,float *d,vDSP_Stride id,vDSP_Length n) {
    for (vDSP_Length i=0;i<n;++i)AT(d,i,id)=AT(a,i,ia)*AT(b,i,ib)+AT(c,i,ic);
}
void vDSP_vsmsa(const float *a,vDSP_Stride ia,const float *b,const float *c,
                float *d,vDSP_Stride id,vDSP_Length n) {
    if (!n) return;
    const float multiply=*b,add=*c;
    for (vDSP_Length i=0;i<n;++i)AT(d,i,id)=AT(a,i,ia)*multiply+add;
}
void vDSP_vsmsma(const float *a,vDSP_Stride ia,const float *b,const float *c,vDSP_Stride ic,
                 const float *d,float *e,vDSP_Stride ie,vDSP_Length n) {
    if (!n) return;
    const float left=*b,right=*d;
    for (vDSP_Length i=0;i<n;++i)AT(e,i,ie)=AT(a,i,ia)*left+AT(c,i,ic)*right;
}
void vDSP_vrvrs(float *a,vDSP_Stride ia,vDSP_Length n) {
    for (vDSP_Length i=0;i<n/2;++i) {
        float original=AT(a,i,ia);
        AT(a,i,ia)=AT(a,n-1-i,ia);
        AT(a,n-1-i,ia)=original;
    }
}
void vDSP_vpythg(const float *a,vDSP_Stride ia,const float *b,vDSP_Stride ib,
                 const float *c,vDSP_Stride ic,const float *d,vDSP_Stride id,float *e,vDSP_Stride ie,
                 vDSP_Length n) {
    for (vDSP_Length i=0;i<n;++i)AT(e,i,ie)=hypotf(AT(a,i,ia)-AT(b,i,ib),AT(c,i,ic)-AT(d,i,id));
}
void vDSP_polar(const float *a,vDSP_Stride ia,float *c,vDSP_Stride ic,vDSP_Length n) {
    for (vDSP_Length i=0;i<n;++i) {
        const float *pair=a+(vDSP_Stride)i*ia;
        float x=pair[0],y=pair[1],*out=c+(vDSP_Stride)i*ic;
        out[0]=hypotf(x,y);out[1]=atan2f(y,x);
    }
}
void vDSP_rect(const float *a,vDSP_Stride ia,float *c,vDSP_Stride ic,vDSP_Length n) {
    for (vDSP_Length i=0;i<n;++i) {
        const float *pair=a+(vDSP_Stride)i*ia;
        float radius=pair[0],angle=pair[1],*out=c+(vDSP_Stride)i*ic;
        out[0]=radius*cosf(angle);out[1]=radius*sinf(angle);
    }
}
void vDSP_maxvi(const float*a,vDSP_Stride ia,float*c,vDSP_Length*idx,vDSP_Length n){
 if(!n){*c=-INFINITY;*idx=0;return;}float best=*a;vDSP_Length at=0;for(vDSP_Length i=1;i<n;i++){float value=AT(a,i,ia);if(value>best){best=value;at=i;}}*c=best;*idx=(vDSP_Length)((vDSP_Stride)at*ia);
}
#define COMPLEX_IO(suffix,T,Complex,Split) \
void vDSP_ctoz##suffix(const Complex*c,vDSP_Stride ic,const Split*z,vDSP_Stride iz,vDSP_Length n){ \
 const T*raw=(const T*)c;for(vDSP_Length i=0;i<n;i++){T re=AT(raw,i,ic),im=raw[(vDSP_Stride)i*ic+1];AT(z->realp,i,iz)=re;AT(z->imagp,i,iz)=im;}} \
void vDSP_ztoc##suffix(const Split*z,vDSP_Stride iz,Complex*c,vDSP_Stride ic,vDSP_Length n){ \
 T*raw=(T*)c;for(vDSP_Length i=0;i<n;i++){T re=AT(z->realp,i,iz),im=AT(z->imagp,i,iz);AT(raw,i,ic)=re;raw[(vDSP_Stride)i*ic+1]=im;}}
COMPLEX_IO(,float,DSPComplex,DSPSplitComplex)
COMPLEX_IO(D,double,DSPDoubleComplex,DSPDoubleSplitComplex)
void vDSP_zvmags(const DSPSplitComplex*z,vDSP_Stride iz,float*c,vDSP_Stride ic,vDSP_Length n){
 for(vDSP_Length i=0;i<n;i++){float re=AT(z->realp,i,iz),im=AT(z->imagp,i,iz);AT(c,i,ic)=re*re+im*im;}
}
void vDSP_zvabs(const DSPSplitComplex *input,vDSP_Stride stride,float *output,vDSP_Stride outputStride,vDSP_Length count) {
    for (vDSP_Length i=0;i<count;++i)
        AT(output,i,outputStride)=hypotf(AT(input->realp,i,stride),AT(input->imagp,i,stride));
}

void vDSP_zvabsD(const DSPDoubleSplitComplex *input,vDSP_Stride stride,double *output,vDSP_Stride outputStride,vDSP_Length count) {
    for (vDSP_Length i=0;i<count;++i)
        AT(output,i,outputStride)=hypot(AT(input->realp,i,stride),AT(input->imagp,i,stride));
}
void vDSP_zvcmul(const DSPSplitComplex *a,vDSP_Stride ia,const DSPSplitComplex *b,vDSP_Stride ib,
                 const DSPSplitComplex *out,vDSP_Stride stride,vDSP_Length count) {
    for (vDSP_Length index=0;index<count;++index) {
        float ar=AT(a->realp,index,ia),ai=AT(a->imagp,index,ia);
        float br=AT(b->realp,index,ib),bi=AT(b->imagp,index,ib);
        AT(out->realp,index,stride)=ar*br+ai*bi;
        AT(out->imagp,index,stride)=ar*bi-ai*br;
    }
}
void vDSP_zrvmul(const DSPSplitComplex *a,vDSP_Stride ia,const float *b,vDSP_Stride ib,
                 const DSPSplitComplex *c,vDSP_Stride ic,vDSP_Length n) {
    for (vDSP_Length i=0;i<n;++i) {
        float re=AT(a->realp,i,ia),im=AT(a->imagp,i,ia),value=AT(b,i,ib);
        AT(c->realp,i,ic)=re*value;
        AT(c->imagp,i,ic)=im*value;
    }
}
void vDSP_zvadd(const DSPSplitComplex *a,vDSP_Stride ia,const DSPSplitComplex *b,vDSP_Stride ib,
                const DSPSplitComplex *c,vDSP_Stride ic,vDSP_Length n) {
    vDSP_vadd(a->realp,ia,b->realp,ib,c->realp,ic,n);
    vDSP_vadd(a->imagp,ia,b->imagp,ib,c->imagp,ic,n);
}
static void complexProduct(const DSPSplitComplex *a,vDSP_Stride ia,const DSPSplitComplex *b,vDSP_Stride ib,
                           const DSPSplitComplex *c,vDSP_Stride ic,const DSPSplitComplex *out,vDSP_Stride io,
                           vDSP_Length n,int conjugate) {
    for (vDSP_Length i=0;i<n;++i) {
        float ar=AT(a->realp,i,ia),ai=AT(a->imagp,i,ia)*(float)conjugate;
        float br=AT(b->realp,i,ib),bi=AT(b->imagp,i,ib);
        float cr=c?AT(c->realp,i,ic):0,ci=c?AT(c->imagp,i,ic):0;
        AT(out->realp,i,io)=ar*br-ai*bi+cr;
        AT(out->imagp,i,io)=ar*bi+ai*br+ci;
    }
}
void vDSP_zvmul(const DSPSplitComplex *a,vDSP_Stride ia,const DSPSplitComplex *b,vDSP_Stride ib,
                const DSPSplitComplex *c,vDSP_Stride ic,vDSP_Length n,int conjugate) {
    complexProduct(a,ia,b,ib,NULL,0,c,ic,n,conjugate<0?-1:1);
}
void vDSP_zvcma(const DSPSplitComplex *a,vDSP_Stride ia,const DSPSplitComplex *b,vDSP_Stride ib,
                const DSPSplitComplex *c,vDSP_Stride ic,const DSPSplitComplex *d,vDSP_Stride id,vDSP_Length n) {
    complexProduct(a,ia,b,ib,c,ic,d,id,n,-1);
}
void vDSP_zvsma(const DSPSplitComplex *a,vDSP_Stride ia,const DSPSplitComplex *scalar,
                const DSPSplitComplex *b,vDSP_Stride ib,const DSPSplitComplex *c,vDSP_Stride ic,vDSP_Length n) {
    if (!n) return;
    float r=*scalar->realp,i=*scalar->imagp;
    const DSPSplitComplex value={&r,&i};
    complexProduct(a,ia,&value,0,b,ib,c,ic,n,1);
}
void vDSP_zvzsml(const DSPSplitComplex *a,vDSP_Stride ia,const DSPSplitComplex *scalar,
                 const DSPSplitComplex *c,vDSP_Stride ic,vDSP_Length n) {
    vDSP_zvsma(a,ia,scalar,NULL,0,c,ic,n);
}
void vDSP_zvphas(const DSPSplitComplex *a,vDSP_Stride ia,float *c,vDSP_Stride ic,vDSP_Length n) {
    for (vDSP_Length i=0;i<n;++i)AT(c,i,ic)=atan2f(AT(a->imagp,i,ia),AT(a->realp,i,ia));
}
void vvexpf(float*c,const float*a,const int*n){for(int i=0;i<*n;i++)c[i]=expf(a[i]);}
void vvpowf(float *output,const float *exponents,const float *bases,const int *count) {
    for (int i=0;i<*count;++i) output[i]=powf(bases[i],exponents[i]);
}
void vvsqrt(double*c,const double*a,const int*n){for(int i=0;i<*n;i++)c[i]=sqrt(a[i]);}
#define FORCE_UNARY(name,T,operation) \
void name(T *output,const T *input,const int *count) { \
    for (int i=0;i<*count;++i)output[i]=operation(input[i]); \
}
FORCE_UNARY(vvexp,double,exp)
FORCE_UNARY(vvexp2f,float,exp2f)
FORCE_UNARY(vvfloorf,float,floorf)
FORCE_UNARY(vvlog,double,log)
FORCE_UNARY(vvlogf,float,logf)
FORCE_UNARY(vvlog2f,float,log2f)
FORCE_UNARY(vvsqrtf,float,sqrtf)
#undef FORCE_UNARY
void vvfmodf(float *out,const float *dividend,const float *divisor,const int *count) {
    for (int i=0;i<*count;++i)out[i]=fmodf(dividend[i],divisor[i]);
}
void vvsincosf(float *sines,float *cosines,const float *input,const int *count) {
    for (int i=0;i<*count;++i) {
        float value=input[i];
        sines[i]=sinf(value);cosines[i]=cosf(value);
    }
}
typedef float SIMD4Float __attribute__((vector_size(16)));
typedef uint32_t SIMD4Word __attribute__((vector_size(16)));
SIMD4Float vfabsf(SIMD4Float input) {
    const SIMD4Word magnitude={0x7fffffff,0x7fffffff,0x7fffffff,0x7fffffff};
    return (SIMD4Float)((SIMD4Word)input & magnitude);
}
/* BLAS negative increments start at the last logical vector element. */
static ptrdiff_t first(int n,int inc){return inc<0?(ptrdiff_t)(1-(ptrdiff_t)n)*inc:0;}
void cblas_scopy(int count,const float *input,int inputStride,float *output,int outputStride) {
    if (count<=0) return;
    ptrdiff_t source=first(count,inputStride),destination=first(count,outputStride);
    for (int index=0;index<count;++index,source+=inputStride,destination+=outputStride)
        output[destination]=input[source];
}
void cblas_saxpy(int n,float alpha,const float*x,int ix,float*y,int iy){
 if(n<=0||alpha==0)return;ptrdiff_t a=first(n,ix),b=first(n,iy);for(int i=0;i<n;i++,a+=ix,b+=iy)y[b]+=alpha*x[a];
}
void cblas_sscal(int n,float alpha,float*x,int ix){
 if(n<=0||ix<=0)return;for(int i=0;i<n;i++)x[(ptrdiff_t)i*ix]*=alpha;
}
void cblas_caxpy(int n,const void*av,const void*xv,int ix,void*yv,int iy){
 if(n<=0)return;const float*a=av,*x=xv;float*y=yv;float ar=a[0],ai=a[1];if(ar==0&&ai==0)return;
 ptrdiff_t p=first(n,ix)*2,q=first(n,iy)*2;for(int i=0;i<n;i++,p+=2*ix,q+=2*iy){float re=x[p],im=x[p+1];y[q]+=ar*re-ai*im;y[q+1]+=ar*im+ai*re;}
}
void cblas_csscal(int n,float alpha,void*xv,int ix){
 if(n<=0||ix<=0)return;float*x=xv;for(int i=0;i<n;i++){ptrdiff_t j=(ptrdiff_t)i*ix*2;x[j]*=alpha;x[j+1]*=alpha;}
}
void cblas_cdotu_sub(int n,const void*xv,int ix,const void*yv,int iy,void*rv){
 const float*x=xv,*y=yv;float*r=rv,re=0,im=0;ptrdiff_t a=first(n,ix)*2,b=first(n,iy)*2;
 for(int i=0;i<n;i++,a+=2*ix,b+=2*iy){re+=x[a]*y[b]-x[a+1]*y[b+1];im+=x[a]*y[b+1]+x[a+1]*y[b];}r[0]=re;r[1]=im;
}
void catlas_saxpby(int n,float alpha,const float*x,int ix,float beta,float*y,int iy){
 if(n<=0)return;ptrdiff_t a=first(n,ix),b=first(n,iy);
 for(int i=0;i<n;i++,a+=ix,b+=iy){float left=alpha==0?0:alpha*x[a],right=beta==0?0:beta*y[b];y[b]=left+right;}
}

/* Public maximum-magnitude reduction. Empty input has magnitude zero. */
void vDSP_maxmgv(const float *input, vDSP_Stride stride, float *output, vDSP_Length count) {
    float maximum = 0;
    for (vDSP_Length i = 0; i < count; ++i) {
        float value = (float)fabs(AT(input, i, stride));
        if (value > maximum)
            maximum = value;
    }
    *output = maximum;
}
void vDSP_maxmgvD(const double *input, vDSP_Stride stride, double *output, vDSP_Length count) {
    double maximum = 0;
    for (vDSP_Length i = 0; i < count; ++i) {
        double value = fabs(AT(input, i, stride));
        if (value > maximum)
            maximum = value;
    }
    *output = maximum;
}

void vDSP_minmgv(const float *input,vDSP_Stride stride,float *output,vDSP_Length count) {
    float minimum=INFINITY;
    for (vDSP_Length i=0;i<count;++i) {
        float magnitude=fabsf(AT(input,i,stride));
        if (magnitude<minimum) minimum=magnitude;
    }
    *output=minimum;
}

void vDSP_minmgvD(const double *input,vDSP_Stride stride,double *output,vDSP_Length count) {
    double minimum=INFINITY;
    for (vDSP_Length i=0;i<count;++i) {
        double magnitude=fabs(AT(input,i,stride));
        if (magnitude<minimum) minimum=magnitude;
    }
    *output=minimum;
}

void vDSP_maxmgvi(const float *input,vDSP_Stride stride,float *output,vDSP_Length *position,vDSP_Length count) {
    float maximum=0;
    vDSP_Length found=0;
    for (vDSP_Length index=0;index<count;++index) {
        float value=fabsf(AT(input,index,stride));
        if (value>maximum) { maximum=value;found=index; }
    }
    *output=maximum;
    *position=(vDSP_Length)((vDSP_Stride)found*stride);
}

void vDSP_maxv(const float *input,vDSP_Stride stride,float *output,vDSP_Length count) {
    float best=-INFINITY;
    for (vDSP_Length index=0;index<count;++index)best=fmaxf(best,AT(input,index,stride));
    *output=best;
}

void vDSP_minv(const float *input,vDSP_Stride stride,float *output,vDSP_Length count) {
    float best=INFINITY;
    for (vDSP_Length index=0;index<count;++index)best=fminf(best,AT(input,index,stride));
    *output=best;
}

void vDSP_vfill(const float *value,float *output,vDSP_Stride stride,vDSP_Length count) {
    if (!count)return;
    float scalar=*value;
    for (vDSP_Length index=0;index<count;++index)AT(output,index,stride)=scalar;
}

void vDSP_vsq(const float *input,vDSP_Stride inputStride,float *output,vDSP_Stride outputStride,vDSP_Length count) {
    for (vDSP_Length index=0;index<count;++index) {
        float value=AT(input,index,inputStride);
        AT(output,index,outputStride)=value*value;
    }
}

#define SWAP_VECTOR(name,T) \
void name(T *a,vDSP_Stride ia,T *b,vDSP_Stride ib,vDSP_Length count) { \
    for (vDSP_Length index=0;index<count;++index) { \
        T value=AT(a,index,ia);AT(a,index,ia)=AT(b,index,ib);AT(b,index,ib)=value; \
    } \
}
SWAP_VECTOR(vDSP_vswap,float)
SWAP_VECTOR(vDSP_vswapD,double)
#undef SWAP_VECTOR

void vDSP_vsma(const float *input,vDSP_Stride inputStride,const float *scalar,const float *addend,
               vDSP_Stride addendStride,float *output,vDSP_Stride outputStride,vDSP_Length count) {
    if (!count)return;
    float factor=*scalar;
    for (vDSP_Length index=0;index<count;++index)
        AT(output,index,outputStride)=AT(input,index,inputStride)*factor+AT(addend,index,addendStride);
}

void vDSP_vrampmul(const float *input,vDSP_Stride inputStride,float *start,const float *step,
                   float *output,vDSP_Stride outputStride,vDSP_Length count) {
    if (!count)return;
    float initial=*start,increment=*step;
    for (vDSP_Length index=0;index<count;++index)
        AT(output,index,outputStride)=AT(input,index,inputStride)*(initial+increment*(float)index);
    *start=initial+increment*(float)count;
}

void vDSP_vramp(const float *start,const float *step,float *output,vDSP_Stride stride,vDSP_Length n) {
    if (!n) return;
    const float first=*start, increment=*step;
    for (vDSP_Length i=0;i<n;++i)AT(output,i,stride)=first+increment*(float)i;
}

void vDSP_vgen(const float *start,const float *end,float *output,vDSP_Stride stride,vDSP_Length n) {
    if (!n) return;
    const float first=*start,last=*end;
    const float step=n>1?(last-first)/(float)(n-1):0;
    for (vDSP_Length i=0;i+1<n;++i)AT(output,i,stride)=first+step*(float)i;
    AT(output,n-1,stride)=n==1?first:last;
}

void vDSP_vrampmul2(const float *left,const float *right,vDSP_Stride stride,float *start,
                    const float *step,float *leftOutput,float *rightOutput,vDSP_Stride outputStride,vDSP_Length n) {
    if (!n) return;
    const float first=*start,increment=*step;
    for (vDSP_Length i=0;i<n;++i) {
        float scale=first+increment*(float)i,leftValue=AT(left,i,stride),rightValue=AT(right,i,stride);
        AT(leftOutput,i,outputStride)=leftValue*scale;
        AT(rightOutput,i,outputStride)=rightValue*scale;
    }
    *start=first+increment*(float)n;
}

void vDSP_vrampmuladd(const float *input,vDSP_Stride stride,float *start,const float *step,
                      float *output,vDSP_Stride outputStride,vDSP_Length n) {
    if (!n) return;
    const float first=*start,increment=*step;
    for (vDSP_Length i=0;i<n;++i)
        AT(output,i,outputStride)+=AT(input,i,stride)*(first+increment*(float)i);
    *start=first+increment*(float)n;
}

void vDSP_vgenp(const float *values,vDSP_Stride valueStride,const float *positions,vDSP_Stride positionStride,
                float *output,vDSP_Stride outputStride,vDSP_Length n,vDSP_Length knots) {
    if (!knots) return;
    vDSP_Length lower=0;
    for (vDSP_Length i=0;i<n;++i) {
        double x=i;
        while (lower+1<knots && x>AT(positions,lower+1,positionStride))++lower;
        const double lo=AT(positions,lower,positionStride);
        float value=AT(values,lower,valueStride);
        if (lower+1<knots && x>lo) {
            double hi=AT(positions,lower+1,positionStride);
            value+=(AT(values,lower+1,valueStride)-value)*(float)((x-lo)/(hi-lo));
        }
        AT(output,i,outputStride)=value;
    }
}

static float linearLookup(const float *table,vDSP_Length size,double position) {
    if (isnan(position)) return NAN;
    if (position<=0) return table[0];
    if (position>=size-1) return table[size-1];
    vDSP_Length index=(vDSP_Length)position;
    double fraction=position-index;
    return (float)((1-fraction)*table[index]+fraction*table[index+1]);
}
void vDSP_vlint(const float *table,const float *positions,vDSP_Stride positionStride,
                float *output,vDSP_Stride outputStride,vDSP_Length n,vDSP_Length size) {
    if (!size) return;
    for (vDSP_Length i=0;i<n;++i)AT(output,i,outputStride)=linearLookup(table,size,AT(positions,i,positionStride));
}
void vDSP_vtabi(const float *positions,vDSP_Stride positionStride,const float *scale,const float *offset,
                const float *table,vDSP_Length size,float *output,vDSP_Stride outputStride,vDSP_Length n) {
    if (!size || !n) return;
    const float factor=*scale,base=*offset;
    for (vDSP_Length i=0;i<n;++i)
        AT(output,i,outputStride)=linearLookup(table,size,factor*AT(positions,i,positionStride)+base);
}
void vDSP_vqint(const float *table,const float *positions,vDSP_Stride positionStride,
                float *output,vDSP_Stride outputStride,vDSP_Length n,vDSP_Length size) {
    if (size<3) return;
    for (vDSP_Length i=0;i<n;++i) {
        double position=AT(positions,i,positionStride);
        if (isnan(position)) {AT(output,i,outputStride)=NAN;continue;}
        position=fmax(0,fmin(position,(double)(size-1)));
        vDSP_Length center=position<1?1:position>=size-2?size-2:(vDSP_Length)position;
        double fraction=position-center, square=fraction*fraction;
        AT(output,i,outputStride)=(float)(.5*(table[center-1]*(square-fraction)
            +table[center]*(2-2*square)+table[center+1]*(square+fraction)));
    }
}
void vDSP_vpoly(const float *coefficients,vDSP_Stride coefficientStride,const float *input,vDSP_Stride stride,
                float *output,vDSP_Stride outputStride,vDSP_Length n,vDSP_Length degree) {
    for (vDSP_Length i=0;i<n;++i) {
        float x=AT(input,i,stride),value=coefficients[0];
        for (vDSP_Length j=0;j<degree;++j)value=value*x+AT(coefficients,j+1,coefficientStride);
        AT(output,i,outputStride)=value;
    }
}

static int floatOrder(float left,float right) {
    if (isnan(left)) return !isnan(right);
    if (isnan(right)) return -1;
    return (left>right)-(left<right);
}
static int doubleOrder(double left,double right) {
    if (isnan(left)) return !isnan(right);
    if (isnan(right)) return -1;
    return (left>right)-(left<right);
}
static int increasingFloat(const void *a,const void *b) { return floatOrder(*(const float *)a,*(const float *)b); }
static int decreasingFloat(const void *a,const void *b) { return increasingFloat(b,a); }
static int increasingDouble(const void *a,const void *b) { return doubleOrder(*(const double *)a,*(const double *)b); }
static int decreasingDouble(const void *a,const void *b) { return increasingDouble(b,a); }
void vDSP_vsort(float *a,vDSP_Length n,int order) {
    if (n>1)qsort(a,n,sizeof(*a),order<0?decreasingFloat:increasingFloat);
}
void vDSP_vsortD(double *a,vDSP_Length n,int order) {
    if (n>1)qsort(a,n,sizeof(*a),order<0?decreasingDouble:increasingDouble);
}

static void siftIndexHeap(const float *values,vDSP_Length *indices,vDSP_Length root,vDSP_Length n,int order) {
    const vDSP_Length saved=indices[root];
    while (root<n/2) {
        vDSP_Length child=2*root+1;
        if (child+1<n && order*floatOrder(values[indices[child]],values[indices[child+1]])<0)++child;
        if (order*floatOrder(values[saved],values[indices[child]])>=0)break;
        indices[root]=indices[child];
        root=child;
    }
    indices[root]=saved;
}
void vDSP_vsorti(const float *values,vDSP_Length *indices,vDSP_Length *temporary,vDSP_Length n,int order) {
    (void)temporary;
    order=order<0?-1:1;
    for (vDSP_Length root=n/2;root>0;--root)siftIndexHeap(values,indices,root-1,n,order);
    for (vDSP_Length length=n;length>1;--length) {
        vDSP_Length value=indices[length-1];
        indices[length-1]=indices[0];indices[0]=value;
        siftIndexHeap(values,indices,0,length-1,order);
    }
}

void vDSP_vswmax(const float *a,vDSP_Stride ia,float *c,vDSP_Stride ic,vDSP_Length n,vDSP_Length window) {
    if (!n || !window || window-1>SIZE_MAX-n) return;
    typedef struct { vDSP_Length index; float value; } WindowEntry;
    WindowEntry local[128], *queue=local;
    if (window>sizeof(local)/sizeof(*local))
        queue=window<=SIZE_MAX/sizeof(*queue)?malloc(window*sizeof(*queue)):NULL;
    if (!queue) {
        for (vDSP_Length i=0;i<n;++i) {
            float maximum=AT(a,i,ia);
            for (vDSP_Length j=1;j<window;++j)maximum=fmaxf(maximum,AT(a,i+j,ia));
            AT(c,i,ic)=maximum;
        }
        return;
    }
    vDSP_Length head=0,used=0,total=n+window-1;
    for (vDSP_Length i=0;i<total;++i) {
        if (used && i>=window && queue[head].index<=i-window) {
            if (++head==window)head=0;
            --used;
        }
        float value=AT(a,i,ia);
        while (used) {
            vDSP_Length back=head+used-1;
            if (back>=window)back-=window;
            const float previous=queue[back].value;
            if (!isnan(previous) && (isnan(value) || previous>value))break;
            --used;
        }
        vDSP_Length end=head+used++;
        if (end>=window)end-=window;
        queue[end]=(WindowEntry){i,value};
        if (i>=window-1)AT(c,i-(window-1),ic)=queue[head].value;
    }
    if (queue!=local)free(queue);
}

static double sumSquares(const float *input,vDSP_Stride stride,vDSP_Length count) {
    double sum=0;
    for (vDSP_Length index=0;index<count;++index) {
        double value=AT(input,index,stride);
        sum+=value*value;
    }
    return sum;
}
void vDSP_svesq(const float *input,vDSP_Stride stride,float *output,vDSP_Length count) {
    *output=(float)sumSquares(input,stride,count);
}
void vDSP_sve(const float *input,vDSP_Stride stride,float *output,vDSP_Length count) {
    double sum=0;
    for (vDSP_Length i=0;i<count;++i) sum+=AT(input,i,stride);
    *output=(float)sum;
}
void vDSP_sveD(const double *input,vDSP_Stride stride,double *output,vDSP_Length count) {
    double sum=0;
    for (vDSP_Length i=0;i<count;++i) sum+=AT(input,i,stride);
    *output=sum;
}
void vDSP_rmsqv(const float *input,vDSP_Stride stride,float *output,vDSP_Length count) {
    *output=count ? (float)sqrt(sumSquares(input,stride,count)/count) : 0;
}

#define TWO_POLE_FILTER(name,T) \
void name(const T *input,vDSP_Stride inputStride,const T *coefficients,T *output, \
          vDSP_Stride outputStride,vDSP_Length count) { \
    if (!count)return; \
    T x0=input[0],x1=input[inputStride],y0=output[0],y1=output[outputStride]; \
    for (vDSP_Length index=0;index<count;++index) { \
        T x=AT(input,index+2,inputStride); \
        T y=x*coefficients[0]+x1*coefficients[1]+x0*coefficients[2]-y1*coefficients[3]-y0*coefficients[4]; \
        AT(output,index+2,outputStride)=y; \
        x0=x1;x1=x;y0=y1;y1=y; \
    } \
}
TWO_POLE_FILTER(vDSP_deq22,float)
TWO_POLE_FILTER(vDSP_deq22D,double)
#undef TWO_POLE_FILTER

void vDSP_nzcros(const float *input,vDSP_Stride stride,vDSP_Length requested,
                 vDSP_Length *lastPosition,vDSP_Length *found,vDSP_Length count) {
    *lastPosition=0;
    *found=0;
    if (!count)return;
    int previous=signbit(input[0]);
    for (vDSP_Length index=1;index<count;++index) {
        int current=signbit(AT(input,index,stride));
        if (current!=previous && ++*found==requested) {
            *lastPosition=(vDSP_Length)((vDSP_Stride)index*stride);
            return;
        }
        previous=current;
    }
}

void vDSP_conv(const float *signal, vDSP_Stride signalStride, const float *filter, vDSP_Stride filterStride,
               float *output, vDSP_Stride outputStride, vDSP_Length outputLength, vDSP_Length filterLength) {
    vDSP_Length i = 0;
    if (signalStride == 1 && outputStride == 1) {
        typedef float fourSamples __attribute__((ext_vector_type(4)));
        for (; outputLength - i >= 4; i += 4) {
            fourSamples sum = {0, 0, 0, 0};
            for (vDSP_Length j = 0; j < filterLength; j++) {
                fourSamples samples;
                __builtin_memcpy(&samples, signal + i + j, sizeof(samples));
                sum += samples * AT(filter, j, filterStride);
            }
            __builtin_memcpy(output + i, &sum, sizeof(sum));
        }
    }
    for (; i < outputLength; i++) {
        float sum = 0;
        for (vDSP_Length j = 0; j < filterLength; j++)
            sum += AT(signal, i + j, signalStride) * AT(filter, j, filterStride);
        AT(output, i, outputStride) = sum;
    }
}

static void cosineWindow(float *output,vDSP_Length count,int flags,double base,double first,double second) {
    if (!count) return;
    const double phase=6.28318530717958647693/(double)count;
    const vDSP_Length length=(flags&vDSP_HALF_WINDOW) ? count/2+count%2 : count;
    for (vDSP_Length i=0;i<length;++i) {
        double cosine=cos(phase*(double)i);
        output[i]=(float)(base-first*cosine+second*(2*cosine*cosine-1));
    }
}

void vDSP_blkman_window(float *output,vDSP_Length count,int flags) {
    cosineWindow(output,count,flags,.42,.5,.08);
}
void vDSP_hamm_window(float *output,vDSP_Length count,int flags) {
    cosineWindow(output,count,flags,.54,.46,0);
}
void vDSP_hann_window(float *output,vDSP_Length count,int flags) {
    double scale=(flags&vDSP_HANN_NORM) ? .81649658092772603273 : .5;
    cosineWindow(output,count,flags,scale,scale,0);
}

void vDSP_distancesq(const float *a,vDSP_Stride ia,const float *b,vDSP_Stride ib,float *result,vDSP_Length n) {
    double sum=0;
    for (vDSP_Length i=0;i<n;++i) {
        double difference=(double)AT(a,i,ia)-AT(b,i,ib);
        sum+=difference*difference;
    }
    *result=(float)sum;
}

#define DOT_PRODUCT(name,T) \
void name(const T *a,vDSP_Stride ia,const T *b,vDSP_Stride ib,T *result,vDSP_Length n) { \
    double sum=0; \
    for (vDSP_Length i=0;i<n;++i)sum+=(double)AT(a,i,ia)*AT(b,i,ib); \
    *result=(T)sum; \
}
DOT_PRODUCT(vDSP_dotpr,float)
DOT_PRODUCT(vDSP_dotprD,double)
#undef DOT_PRODUCT

void vDSP_meanv(const float *a,vDSP_Stride ia,float *result,vDSP_Length n) {
    double sum=0;
    for (vDSP_Length i=0;i<n;++i)sum+=AT(a,i,ia);
    *result=n?(float)(sum/n):0;
}
void vDSP_meanvD(const double *a,vDSP_Stride ia,double *result,vDSP_Length n) {
    double sum;
    vDSP_sveD(a,ia,&sum,n);
    *result=n?sum/n:0;
}
void vDSP_svemg(const float *a,vDSP_Stride ia,float *result,vDSP_Length n) {
    double sum=0;
    for (vDSP_Length i=0;i<n;++i)sum+=fabsf(AT(a,i,ia));
    *result=(float)sum;
}

void vDSP_maxvD(const double *a,vDSP_Stride ia,double *result,vDSP_Length n) {
    double maximum=-INFINITY;
    for (vDSP_Length i=0;i<n;++i)maximum=fmax(maximum,AT(a,i,ia));
    *result=maximum;
}
void vDSP_minvD(const double *a,vDSP_Stride ia,double *result,vDSP_Length n) {
    double minimum=INFINITY;
    for (vDSP_Length i=0;i<n;++i)minimum=fmin(minimum,AT(a,i,ia));
    *result=minimum;
}
#define EXTREMUM_WITH_INDEX(name,T,initial,operation,comparison) \
void name(const T *a,vDSP_Stride ia,T *result,vDSP_Length *position,vDSP_Length n) { \
    T best=n?(operation(a[0])):initial; \
    vDSP_Length found=0; \
    for (vDSP_Length i=1;i<n;++i) { \
        T value=operation(AT(a,i,ia)); \
        if (value comparison best) { best=value;found=i; } \
    } \
    *result=best;*position=(vDSP_Length)((vDSP_Stride)found*ia); \
}
#define IDENTITY(x) (x)
EXTREMUM_WITH_INDEX(vDSP_minvi,float,INFINITY,IDENTITY,<)
EXTREMUM_WITH_INDEX(vDSP_minviD,double,INFINITY,IDENTITY,<)
EXTREMUM_WITH_INDEX(vDSP_maxviD,double,-INFINITY,IDENTITY,>)
EXTREMUM_WITH_INDEX(vDSP_minmgvi,float,INFINITY,fabsf,<)
#undef IDENTITY
#undef EXTREMUM_WITH_INDEX
