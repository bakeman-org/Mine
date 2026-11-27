/* SPDX-License-Identifier: MIT -- row-vector Core Animation transform arithmetic. */
#include <QuartzCore/CATransform3D.h>
#include <math.h>
const CATransform3D CATransform3DIdentity={1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1};
const struct CAFrameRateRange { float minimum,maximum,preferred; } CAFrameRateRangeDefault={0,0,0};
bool CATransform3DEqualToTransform(CATransform3D a,CATransform3D b){const CGFloat *x=&a.m11,*y=&b.m11;for(int i=0;i<16;++i)if(x[i]!=y[i])return false;return true;}
bool CATransform3DIsIdentity(CATransform3D a){return CATransform3DEqualToTransform(a,CATransform3DIdentity);}
CATransform3D CATransform3DMakeTranslation(CGFloat x,CGFloat y,CGFloat z){CATransform3D a=CATransform3DIdentity;a.m41=x;a.m42=y;a.m43=z;return a;}
CATransform3D CATransform3DMakeScale(CGFloat x,CGFloat y,CGFloat z){CATransform3D a=CATransform3DIdentity;a.m11=x;a.m22=y;a.m33=z;return a;}
CATransform3D CATransform3DConcat(CATransform3D a,CATransform3D b){CATransform3D c;const CGFloat *x=&a.m11,*y=&b.m11;CGFloat *z=&c.m11;for(int i=0;i<4;++i)for(int j=0;j<4;++j){z[i*4+j]=0;for(int k=0;k<4;++k)z[i*4+j]+=x[i*4+k]*y[k*4+j];}return c;}
CATransform3D CATransform3DMakeRotation(CGFloat angle,CGFloat x,CGFloat y,CGFloat z){CGFloat n=sqrt(x*x+y*y+z*z);if(n==0||!isfinite(n))return CATransform3DIdentity;x/=n;y/=n;z/=n;CGFloat c=cos(angle),s=sin(angle),v=1-c;CATransform3D r={x*x*v+c,x*y*v+z*s,x*z*v-y*s,0,x*y*v-z*s,y*y*v+c,y*z*v+x*s,0,x*z*v+y*s,y*z*v-x*s,z*z*v+c,0,0,0,0,1};return r;}
CATransform3D CATransform3DTranslate(CATransform3D t,CGFloat x,CGFloat y,CGFloat z){return CATransform3DConcat(CATransform3DMakeTranslation(x,y,z),t);}
CATransform3D CATransform3DScale(CATransform3D t,CGFloat x,CGFloat y,CGFloat z){return CATransform3DConcat(CATransform3DMakeScale(x,y,z),t);}
CATransform3D CATransform3DRotate(CATransform3D t,CGFloat angle,CGFloat x,CGFloat y,CGFloat z){return CATransform3DConcat(CATransform3DMakeRotation(angle,x,y,z),t);}
CATransform3D CATransform3DInvert(CATransform3D t){CGFloat a[4][8];const CGFloat *p=&t.m11;for(int i=0;i<4;++i)for(int j=0;j<8;++j)a[i][j]=j<4?p[i*4+j]:(i==j-4);for(int k=0;k<4;++k){int pivot=k;for(int i=k+1;i<4;++i)if(fabs(a[i][k])>fabs(a[pivot][k]))pivot=i;if(a[pivot][k]==0)return t;if(pivot!=k)for(int j=0;j<8;++j){CGFloat v=a[pivot][j];a[pivot][j]=a[k][j];a[k][j]=v;}CGFloat q=a[k][k];for(int j=0;j<8;++j)a[k][j]/=q;for(int i=0;i<4;++i)if(i!=k){CGFloat q=a[i][k];for(int j=0;j<8;++j)a[i][j]-=q*a[k][j];}}CATransform3D out;CGFloat *d=&out.m11;for(int i=0;i<4;++i)for(int j=0;j<4;++j)d[i*4+j]=a[i][j+4];return out;}
CATransform3D CATransform3DMakeAffineTransform(CGAffineTransform a){CATransform3D t=CATransform3DIdentity;t.m11=a.a;t.m12=a.b;t.m21=a.c;t.m22=a.d;t.m41=a.tx;t.m42=a.ty;return t;}
bool CATransform3DIsAffine(CATransform3D t){return t.m13==0&&t.m14==0&&t.m23==0&&t.m24==0&&t.m31==0&&t.m32==0&&t.m33==1&&t.m34==0&&t.m43==0&&t.m44==1;}
CGAffineTransform CATransform3DGetAffineTransform(CATransform3D t){return (CGAffineTransform){t.m11,t.m12,t.m21,t.m22,t.m41,t.m42};}
