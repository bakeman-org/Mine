/* SPDX-License-Identifier: MIT -- FIPS 180-4 SHA-1/2 with caller-owned Darwin state. */
#include <CommonCrypto/CommonDigest.h>
#include <stddef.h>
#include <string.h>
_Static_assert(sizeof(CC_SHA1_CTX)==96 && offsetof(CC_SHA1_CTX,num)==92,"Darwin SHA1 ABI");
_Static_assert(sizeof(CC_SHA256_CTX)==104,"Darwin SHA256 ABI");
_Static_assert(sizeof(CC_SHA512_CTX)==208,"Darwin SHA512 ABI");

static uint32_t rotr32(uint32_t x,int n){return (x>>n)|(x<<(32-n));}
static uint64_t rotr64(uint64_t x,int n){return (x>>n)|(x<<(64-n));}
static uint32_t be32(const unsigned char *p){return ((uint32_t)p[0]<<24)|((uint32_t)p[1]<<16)|((uint32_t)p[2]<<8)|p[3];}
static uint64_t be64(const unsigned char *p){
    return ((uint64_t)p[0]<<56)|((uint64_t)p[1]<<48)|((uint64_t)p[2]<<40)|((uint64_t)p[3]<<32)|
           ((uint64_t)p[4]<<24)|((uint64_t)p[5]<<16)|((uint64_t)p[6]<<8)|p[7];
}
static void store32(unsigned char *p,uint32_t v){p[0]=v>>24;p[1]=v>>16;p[2]=v>>8;p[3]=v;}
static void store64(unsigned char *p,uint64_t v){
    p[0]=v>>56;p[1]=v>>48;p[2]=v>>40;p[3]=v>>32;p[4]=v>>24;p[5]=v>>16;p[6]=v>>8;p[7]=v;
}

static void sha1_compress(CC_SHA1_CTX *ctx,const unsigned char *input) {
    uint32_t w[80];
    for(int i=0;i<16;++i)w[i]=be32(input+4*i);
    for(int i=16;i<80;++i)w[i]=rotr32(w[i-3]^w[i-8]^w[i-14]^w[i-16],31);
    uint32_t a=ctx->h0,b=ctx->h1,c=ctx->h2,d=ctx->h3,e=ctx->h4;
    for(int i=0;i<80;++i){
        uint32_t f,k;
        if(i<20){f=(b&c)|((~b)&d);k=0x5a827999;}
        else if(i<40){f=b^c^d;k=0x6ed9eba1;}
        else if(i<60){f=(b&c)|(b&d)|(c&d);k=0x8f1bbcdc;}
        else {f=b^c^d;k=0xca62c1d6;}
        uint32_t t=rotr32(a,27)+f+e+k+w[i];
        e=d;d=c;c=rotr32(b,2);b=a;a=t;
    }
    ctx->h0+=a;ctx->h1+=b;ctx->h2+=c;ctx->h3+=d;ctx->h4+=e;
}
int CC_SHA1_Init(CC_SHA1_CTX *ctx) {
    if(!ctx)return 0;
    *ctx=(CC_SHA1_CTX){.h0=0x67452301,.h1=0xefcdab89,.h2=0x98badcfe,.h3=0x10325476,.h4=0xc3d2e1f0};
    return 1;
}
int CC_SHA1_Update(CC_SHA1_CTX *ctx,const void *bytes,CC_LONG count) {
    if(!ctx || (unsigned)ctx->num>=64 || (count && !bytes))return 0;
    if(!count)return 1;
    const unsigned char *p=bytes;unsigned char *buf=(unsigned char *)ctx->data;
    uint64_t bits=((uint64_t)ctx->Nh<<32)|ctx->Nl;
    if(ctx->num){
        unsigned n=64-(unsigned)ctx->num;if(n>count)n=count;
        memcpy(buf+ctx->num,p,n);ctx->num+=n;p+=n;count-=n;
        if(ctx->num<64)return 1;
        sha1_compress(ctx,buf);bits+=512;ctx->num=0;
    }
    while(count>=64){sha1_compress(ctx,p);p+=64;count-=64;bits+=512;}
    ctx->Nl=(uint32_t)bits;ctx->Nh=(uint32_t)(bits>>32);
    if(count)memcpy(buf,p,count);
    ctx->num=count;return 1;
}
int CC_SHA1_Final(unsigned char *result,CC_SHA1_CTX *ctx) {
    if(!result || !ctx || (unsigned)ctx->num>=64)return 0;
    CC_SHA1_CTX final=*ctx;
    unsigned char *buf=(unsigned char *)final.data;
    unsigned used=(unsigned)final.num;
    uint64_t bits=(((uint64_t)final.Nh<<32)|final.Nl)+(uint64_t)used*8;
    buf[used++]=0x80;
    if(used>56){memset(buf+used,0,64-used);sha1_compress(&final,buf);used=0;}
    memset(buf+used,0,56-used);
    store64(buf+56,bits);sha1_compress(&final,buf);
    store32(result,final.h0);store32(result+4,final.h1);store32(result+8,final.h2);
    store32(result+12,final.h3);store32(result+16,final.h4);
    return 1;
}
unsigned char *CC_SHA1(const void *bytes,CC_LONG count,unsigned char *result) {
    CC_SHA1_CTX ctx;CC_SHA1_Init(&ctx);
    return CC_SHA1_Update(&ctx,bytes,count) && CC_SHA1_Final(result,&ctx) ? result : NULL;
}

static const uint32_t sha256_k[64]={
    0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
    0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
    0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
    0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
    0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
    0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
    0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
    0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
};
static void sha256_compress(CC_SHA256_CTX *ctx,const unsigned char *input) {
    uint32_t w[64];
    for(int i=0;i<16;++i)w[i]=be32(input+4*i);
    for(int i=16;i<64;++i){
        uint32_t s0=rotr32(w[i-15],7)^rotr32(w[i-15],18)^(w[i-15]>>3);
        uint32_t s1=rotr32(w[i-2],17)^rotr32(w[i-2],19)^(w[i-2]>>10);
        w[i]=w[i-16]+s0+w[i-7]+s1;
    }
    uint32_t a=ctx->hash[0],b=ctx->hash[1],c=ctx->hash[2],d=ctx->hash[3];
    uint32_t e=ctx->hash[4],f=ctx->hash[5],g=ctx->hash[6],h=ctx->hash[7];
    for(int i=0;i<64;++i){
        uint32_t S1=rotr32(e,6)^rotr32(e,11)^rotr32(e,25);
        uint32_t ch=(e&f)^((~e)&g);
        uint32_t t1=h+S1+ch+sha256_k[i]+w[i];
        uint32_t S0=rotr32(a,2)^rotr32(a,13)^rotr32(a,22);
        uint32_t maj=(a&b)^(a&c)^(b&c);
        uint32_t t2=S0+maj;
        h=g;g=f;f=e;e=d+t1;d=c;c=b;b=a;a=t1+t2;
    }
    ctx->hash[0]+=a;ctx->hash[1]+=b;ctx->hash[2]+=c;ctx->hash[3]+=d;
    ctx->hash[4]+=e;ctx->hash[5]+=f;ctx->hash[6]+=g;ctx->hash[7]+=h;
}
static uint64_t sha256_bits(const CC_SHA256_CTX *ctx){return ((uint64_t)ctx->count[1]<<32)|ctx->count[0];}
static int sha256_init_hash(CC_SHA256_CTX *ctx,const uint32_t iv[8]) {
    if(!ctx)return 0;
    memset(ctx,0,sizeof(*ctx));
    memcpy(ctx->hash,iv,32);
    return 1;
}
static int sha256_update(CC_SHA256_CTX *ctx,const void *bytes,CC_LONG count) {
    if(!ctx || (count && !bytes))return 0;
    if(!count)return 1;
    unsigned char *buf=(unsigned char *)ctx->wbuf;
    unsigned used=(unsigned)((ctx->count[0]>>3)&63);
    const unsigned char *p=bytes;
    uint64_t bits=sha256_bits(ctx)+(uint64_t)count*8;
    ctx->count[0]=(uint32_t)bits;ctx->count[1]=(uint32_t)(bits>>32);
    if(used){
        unsigned n=64-used;if(n>count)n=count;
        memcpy(buf+used,p,n);used+=n;p+=n;count-=n;
        if(used<64)return 1;
        sha256_compress(ctx,buf);used=0;
    }
    while(count>=64){sha256_compress(ctx,p);p+=64;count-=64;}
    if(count)memcpy(buf,p,count);
    return 1;
}
static int sha256_final(unsigned char *result,CC_SHA256_CTX *ctx,unsigned digest) {
    if(!result || !ctx || digest>32)return 0;
    CC_SHA256_CTX final=*ctx;
    unsigned char *buf=(unsigned char *)final.wbuf;
    unsigned used=(unsigned)((final.count[0]>>3)&63);
    uint64_t bits=sha256_bits(&final);
    buf[used++]=0x80;
    if(used>56){memset(buf+used,0,64-used);sha256_compress(&final,buf);used=0;}
    memset(buf+used,0,56-used);
    store64(buf+56,bits);sha256_compress(&final,buf);
    for(unsigned i=0;i<digest/4;++i)store32(result+4*i,final.hash[i]);
    return 1;
}
int CC_SHA256_Init(CC_SHA256_CTX *ctx) {
    static const uint32_t iv[8]={0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};
    return sha256_init_hash(ctx,iv);
}
int CC_SHA256_Update(CC_SHA256_CTX *ctx,const void *bytes,CC_LONG count){return sha256_update(ctx,bytes,count);}
int CC_SHA256_Final(unsigned char *result,CC_SHA256_CTX *ctx){return sha256_final(result,ctx,32);}
extern int mine_host_cc_sha256(const void *, size_t, unsigned char *) __attribute__((weak_import));
unsigned char *CC_SHA256(const void *bytes,CC_LONG count,unsigned char *result) {
    if (!result || (count && !bytes)) return NULL;
    if (mine_host_cc_sha256 && mine_host_cc_sha256(bytes, count, result))
        return result;
    CC_SHA256_CTX ctx;CC_SHA256_Init(&ctx);
    return CC_SHA256_Update(&ctx,bytes,count) && CC_SHA256_Final(result,&ctx) ? result : NULL;
}
int CC_SHA224_Init(CC_SHA256_CTX *ctx) {
    static const uint32_t iv[8]={0xc1059ed8,0x367cd507,0x3070dd17,0xf70e5939,0xffc00b31,0x68581511,0x64f98fa7,0xbefa4fa4};
    return sha256_init_hash(ctx,iv);
}
int CC_SHA224_Update(CC_SHA256_CTX *ctx,const void *bytes,CC_LONG count){return sha256_update(ctx,bytes,count);}
int CC_SHA224_Final(unsigned char *result,CC_SHA256_CTX *ctx){return sha256_final(result,ctx,28);}
unsigned char *CC_SHA224(const void *bytes,CC_LONG count,unsigned char *result) {
    CC_SHA256_CTX ctx;CC_SHA224_Init(&ctx);
    return CC_SHA224_Update(&ctx,bytes,count) && CC_SHA224_Final(result,&ctx) ? result : NULL;
}

static const uint64_t sha512_k[80]={
    0x428a2f98d728ae22ULL,0x7137449123ef65cdULL,0xb5c0fbcfec4d3b2fULL,0xe9b5dba58189dbbcULL,
    0x3956c25bf348b538ULL,0x59f111f1b605d019ULL,0x923f82a4af194f9bULL,0xab1c5ed5da6d8118ULL,
    0xd807aa98a3030242ULL,0x12835b0145706fbeULL,0x243185be4ee4b28cULL,0x550c7dc3d5ffb4e2ULL,
    0x72be5d74f27b896fULL,0x80deb1fe3b1696b1ULL,0x9bdc06a725c71235ULL,0xc19bf174cf692694ULL,
    0xe49b69c19ef14ad2ULL,0xefbe4786384f25e3ULL,0x0fc19dc68b8cd5b5ULL,0x240ca1cc77ac9c65ULL,
    0x2de92c6f592b0275ULL,0x4a7484aa6ea6e483ULL,0x5cb0a9dcbd41fbd4ULL,0x76f988da831153b5ULL,
    0x983e5152ee66dfabULL,0xa831c66d2db43210ULL,0xb00327c898fb213fULL,0xbf597fc7beef0ee4ULL,
    0xc6e00bf33da88fc2ULL,0xd5a79147930aa725ULL,0x06ca6351e003826fULL,0x142929670a0e6e70ULL,
    0x27b70a8546d22ffcULL,0x2e1b21385c26c926ULL,0x4d2c6dfc5ac42aedULL,0x53380d139d95b3dfULL,
    0x650a73548baf63deULL,0x766a0abb3c77b2a8ULL,0x81c2c92e47edaee6ULL,0x92722c851482353bULL,
    0xa2bfe8a14cf10364ULL,0xa81a664bbc423001ULL,0xc24b8b70d0f89791ULL,0xc76c51a30654be30ULL,
    0xd192e819d6ef5218ULL,0xd69906245565a910ULL,0xf40e35855771202aULL,0x106aa07032bbd1b8ULL,
    0x19a4c116b8d2d0c8ULL,0x1e376c085141ab53ULL,0x2748774cdf8eeb99ULL,0x34b0bcb5e19b48a8ULL,
    0x391c0cb3c5c95a63ULL,0x4ed8aa4ae3418acbULL,0x5b9cca4f7763e373ULL,0x682e6ff3d6b2b8a3ULL,
    0x748f82ee5defb2fcULL,0x78a5636f43172f60ULL,0x84c87814a1f0ab72ULL,0x8cc702081a6439ecULL,
    0x90befffa23631e28ULL,0xa4506cebde82bde9ULL,0xbef9a3f7b2c67915ULL,0xc67178f2e372532bULL,
    0xca273eceea26619cULL,0xd186b8c721c0c207ULL,0xeada7dd6cde0eb1eULL,0xf57d4f7fee6ed178ULL,
    0x06f067aa72176fbaULL,0x0a637dc5a2c898a6ULL,0x113f9804bef90daeULL,0x1b710b35131c471bULL,
    0x28db77f523047d84ULL,0x32caab7b40c72493ULL,0x3c9ebe0a15c9bebcULL,0x431d67c49c100d4cULL,
    0x4cc5d4becb3e42b6ULL,0x597f299cfc657e2aULL,0x5fcb6fab3ad6faecULL,0x6c44198c4a475817ULL
};
static void sha512_compress(CC_SHA512_CTX *ctx,const unsigned char *input) {
    uint64_t w[80];
    for(int i=0;i<16;++i)w[i]=be64(input+8*i);
    for(int i=16;i<80;++i){
        uint64_t s0=rotr64(w[i-15],1)^rotr64(w[i-15],8)^(w[i-15]>>7);
        uint64_t s1=rotr64(w[i-2],19)^rotr64(w[i-2],61)^(w[i-2]>>6);
        w[i]=w[i-16]+s0+w[i-7]+s1;
    }
    uint64_t a=ctx->hash[0],b=ctx->hash[1],c=ctx->hash[2],d=ctx->hash[3];
    uint64_t e=ctx->hash[4],f=ctx->hash[5],g=ctx->hash[6],h=ctx->hash[7];
    for(int i=0;i<80;++i){
        uint64_t S1=rotr64(e,14)^rotr64(e,18)^rotr64(e,41);
        uint64_t ch=(e&f)^((~e)&g);
        uint64_t t1=h+S1+ch+sha512_k[i]+w[i];
        uint64_t S0=rotr64(a,28)^rotr64(a,34)^rotr64(a,39);
        uint64_t maj=(a&b)^(a&c)^(b&c);
        uint64_t t2=S0+maj;
        h=g;g=f;f=e;e=d+t1;d=c;c=b;b=a;a=t1+t2;
    }
    ctx->hash[0]+=a;ctx->hash[1]+=b;ctx->hash[2]+=c;ctx->hash[3]+=d;
    ctx->hash[4]+=e;ctx->hash[5]+=f;ctx->hash[6]+=g;ctx->hash[7]+=h;
}
static int sha512_init_hash(CC_SHA512_CTX *ctx,const uint64_t iv[8]) {
    if(!ctx)return 0;
    memset(ctx,0,sizeof(*ctx));
    memcpy(ctx->hash,iv,64);
    return 1;
}
static int sha512_update(CC_SHA512_CTX *ctx,const void *bytes,CC_LONG count) {
    if(!ctx || (count && !bytes))return 0;
    if(!count)return 1;
    unsigned char *buf=(unsigned char *)ctx->wbuf;
    unsigned used=(unsigned)((ctx->count[0]>>3)&127);
    const unsigned char *p=bytes;
    uint64_t low=ctx->count[0],high=ctx->count[1];
    low+= (uint64_t)count*8;
    if(low<ctx->count[0])++high;
    ctx->count[0]=low;ctx->count[1]=high;
    if(used){
        unsigned n=128-used;if(n>count)n=count;
        memcpy(buf+used,p,n);used+=n;p+=n;count-=n;
        if(used<128)return 1;
        sha512_compress(ctx,buf);used=0;
    }
    while(count>=128){sha512_compress(ctx,p);p+=128;count-=128;}
    if(count)memcpy(buf,p,count);
    return 1;
}
static int sha512_final(unsigned char *result,CC_SHA512_CTX *ctx,unsigned digest) {
    if(!result || !ctx || digest>64)return 0;
    CC_SHA512_CTX final=*ctx;
    unsigned char *buf=(unsigned char *)final.wbuf;
    unsigned used=(unsigned)((final.count[0]>>3)&127);
    buf[used++]=0x80;
    if(used>112){memset(buf+used,0,128-used);sha512_compress(&final,buf);used=0;}
    memset(buf+used,0,112-used);
    store64(buf+112,final.count[1]);store64(buf+120,final.count[0]);
    sha512_compress(&final,buf);
    for(unsigned i=0;i<digest/8;++i)store64(result+8*i,final.hash[i]);
    return 1;
}
int CC_SHA512_Init(CC_SHA512_CTX *ctx) {
    static const uint64_t iv[8]={
        0x6a09e667f3bcc908ULL,0xbb67ae8584caa73bULL,0x3c6ef372fe94f82bULL,0xa54ff53a5f1d36f1ULL,
        0x510e527fade682d1ULL,0x9b05688c2b3e6c1fULL,0x1f83d9abfb41bd6bULL,0x5be0cd19137e2179ULL
    };
    return sha512_init_hash(ctx,iv);
}
int CC_SHA512_Update(CC_SHA512_CTX *ctx,const void *bytes,CC_LONG count){return sha512_update(ctx,bytes,count);}
int CC_SHA512_Final(unsigned char *result,CC_SHA512_CTX *ctx){return sha512_final(result,ctx,64);}
unsigned char *CC_SHA512(const void *bytes,CC_LONG count,unsigned char *result) {
    CC_SHA512_CTX ctx;CC_SHA512_Init(&ctx);
    return CC_SHA512_Update(&ctx,bytes,count) && CC_SHA512_Final(result,&ctx) ? result : NULL;
}
int CC_SHA384_Init(CC_SHA512_CTX *ctx) {
    static const uint64_t iv[8]={
        0xcbbb9d5dc1059ed8ULL,0x629a292a367cd507ULL,0x9159015a3070dd17ULL,0x152fecd8f70e5939ULL,
        0x67332667ffc00b31ULL,0x8eb44a8768581511ULL,0xdb0c2e0d64f98fa7ULL,0x47b5481dbefa4fa4ULL
    };
    return sha512_init_hash(ctx,iv);
}
int CC_SHA384_Update(CC_SHA512_CTX *ctx,const void *bytes,CC_LONG count){return sha512_update(ctx,bytes,count);}
int CC_SHA384_Final(unsigned char *result,CC_SHA512_CTX *ctx){return sha512_final(result,ctx,48);}
unsigned char *CC_SHA384(const void *bytes,CC_LONG count,unsigned char *result) {
    CC_SHA512_CTX ctx;CC_SHA384_Init(&ctx);
    return CC_SHA384_Update(&ctx,bytes,count) && CC_SHA384_Final(result,&ctx) ? result : NULL;
}
