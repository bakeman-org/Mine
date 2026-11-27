/* SPDX-License-Identifier: MIT -- real guest ABI / NIST / streaming checks. */
#include <CommonCrypto/CommonCryptor.h>
#include <mine/crypto_abi.h>
#include <stdio.h>
#include <string.h>
static unsigned checks,failures;
#define CHECK(v) do{checks++;if(!(v)){failures++;fprintf(stderr,"FAIL line=%d %s\n",__LINE__,#v);}}while(0)
static size_t unhex(const char *s,unsigned char *out){size_t n=strlen(s)/2;for(size_t i=0;i<n;i++){unsigned x=0;sscanf(s+i*2,"%2x",&x);out[i]=(unsigned char)x;}return n;}
struct V{const char *name;unsigned mode,options;const char *key,*iv,*cipher;};
static struct V vectors[]={
{"ECB128",1,0,"2b7e151628aed2a6abf7158809cf4f3c","000102030405060708090a0b0c0d0e0f","3ad77bb40d7a3660a89ecaf32466ef97f5d3d58503b9699de785895a96fdbaaf43b1cd7f598ece23881b00e3ed0306887b0c785e27e8ad3f8223207104725dd4"},
{"CBC128",2,0,"2b7e151628aed2a6abf7158809cf4f3c","000102030405060708090a0b0c0d0e0f","7649abac8119b246cee98e9b12e9197d5086cb9b507219ee95db113a917678b273bed6b8e3c1743b7116e69e222295163ff1caa1681fac09120eca307586e1a7"},
{"CFB128",3,0,"2b7e151628aed2a6abf7158809cf4f3c","000102030405060708090a0b0c0d0e0f","3b3fd92eb72dad20333449f8e83cfb4ac8a64537a0b3a93fcde3cdad9f1ce58b26751f67a3cbb140b1808cf187a4f4dfc04b05357c5d1c0eeac4c66f9ff7f2e6"},
{"CTR128",4,2,"2b7e151628aed2a6abf7158809cf4f3c","f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff","874d6191b620e3261bef6864990db6ce9806f66b7970fdff8617187bb9fffdff5ae4df3edbd5d35e5b4f09020db03eab1e031dda2fbe03d1792170a0f3009cee"},
{"OFB128",7,0,"2b7e151628aed2a6abf7158809cf4f3c","000102030405060708090a0b0c0d0e0f","3b3fd92eb72dad20333449f8e83cfb4a7789508d16918f03f53c52dac54ed8259740051e9c5fecf64344f7a82260edcc304c6528f659c77866a510d9c1d6ae5e"},
{"CBC192",2,0,"8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b","000102030405060708090a0b0c0d0e0f","4f021db243bc633d7178183a9fa071e8b4d9ada9ad7dedf4e5e738763f69145a571b242012fb7ae07fa9baac3df102e008b0e27988598881d920a9e64f5615cd"},
{"CBC256",2,0,"603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4","000102030405060708090a0b0c0d0e0f","f58c4c04d6e5f1ba779eabfb5f7bfbd69cfc4e967edb808d679f777bc6702c7d39f23369a9d9bacfa530e26304231461b2eb05e2c39be9fcda6c19078c6a9d1b"},
};
int main(void){
 unsigned char plain[64],key[32],iv[16],cipher[80],out[128];size_t moved,total;CCCryptorRef ref;
 unhex("6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e5130c81c46a35ce411e5fbc1191a0a52eff69f2445df4f9b17ad2b417be66c3710",plain);
 CHECK(sizeof(mine_cc_parameters)==72);CHECK(mine_host_cc_live_contexts()==0);
 for(unsigned i=0;i<sizeof(vectors)/sizeof(vectors[0]);i++)for(unsigned op=0;op<2;op++){
  size_t kn=unhex(vectors[i].key,key);unhex(vectors[i].iv,iv);unhex(vectors[i].cipher,cipher);ref=NULL;
  CHECK(CCCryptorCreateWithMode(op,vectors[i].mode,0,0,iv,key,kn,NULL,0,0,vectors[i].options,&ref)==0&&ref);
  key[0]^=255;iv[0]^=255; /* context owns key/IV state after create */
  const unsigned char *input=op?cipher:plain;const unsigned char *expected=op?plain:cipher;size_t chunks[]={1,15,17,31},position=0;total=0;
  for(unsigned j=0;j<4;j++){moved=999;CHECK(CCCryptorUpdate(ref,input+position,chunks[j],out+total,sizeof(out)-total,&moved)==0);position+=chunks[j];total+=moved;}
  CHECK(CCCryptorFinal(ref,out+total,sizeof(out)-total,&moved)==0);total+=moved;CHECK(total==64&&!memcmp(out,expected,64));CHECK(CCCryptorRelease(ref)==0);
 }
 unhex(vectors[3].key,key);unhex(vectors[3].iv,iv);unhex(vectors[3].cipher,cipher);CHECK(CCCryptorCreateWithMode(0,4,0,0,iv,key,16,NULL,0,0,2,&ref)==0);memset(out,0xa5,sizeof(out));moved=123;
 CHECK(CCCryptorUpdate(ref,plain,64,out,63,&moved)==kCCBufferTooSmall&&moved==0&&out[0]==0xa5);CHECK(CCCryptorUpdate(ref,plain,64,out,64,&moved)==0&&moved==64&&!memcmp(out,cipher,64));CCCryptorRef stale=ref;CHECK(CCCryptorRelease(ref)==0);CHECK(CCCryptorRelease(stale)==kCCParamError);
 unhex(vectors[1].key,key);unhex(vectors[1].iv,iv);unhex(vectors[1].cipher,cipher);CHECK(CCCryptorCreateWithMode(0,2,0,0,iv,key,16,NULL,0,0,0,&ref)==0);CHECK(CCCryptorUpdate(ref,plain,15,out,0,&moved)==0&&moved==0);CHECK(CCCryptorUpdate(ref,plain+15,1,out,15,&moved)==kCCBufferTooSmall&&moved==0);CHECK(CCCryptorUpdate(ref,plain+15,1,out,16,&moved)==0&&moved==16&&!memcmp(out,cipher,16));CHECK(CCCryptorRelease(ref)==0);
 unsigned char padded[32];unhex("9e45fe1ed2626800677c097252290fc6",padded);const unsigned char message[]="Padding-check";
 CHECK(CCCryptorCreateWithMode(0,2,0,1,iv,key,16,NULL,0,0,0,&ref)==0);CHECK(CCCryptorUpdate(ref,message,13,out,0,&moved)==0&&moved==0);CHECK(CCCryptorFinal(ref,out,15,&moved)==kCCBufferTooSmall&&moved==0);CHECK(CCCryptorFinal(ref,out,16,&moved)==0&&moved==16&&!memcmp(out,padded,16));CHECK(CCCryptorUpdate(ref,NULL,0,out,16,&moved)==kCCCallSequenceError);CHECK(CCCryptorRelease(ref)==0);
 CHECK(CCCryptorCreateWithMode(1,2,0,1,iv,key,16,NULL,0,0,0,&ref)==0);CHECK(CCCryptorUpdate(ref,padded,16,out,0,&moved)==0&&moved==0);CHECK(CCCryptorFinal(ref,out,12,&moved)==kCCBufferTooSmall&&moved==0);CHECK(CCCryptorFinal(ref,out,13,&moved)==0&&moved==13&&!memcmp(out,message,13));CHECK(CCCryptorRelease(ref)==0);
 padded[15]^=128;CHECK(CCCryptorCreateWithMode(1,2,0,1,iv,key,16,NULL,0,0,0,&ref)==0);CHECK(CCCryptorUpdate(ref,padded,16,out,0,&moved)==0);CHECK(CCCryptorFinal(ref,out,sizeof(out),&moved)==kCCDecodeError&&moved==0);CHECK(CCCryptorUpdate(ref,NULL,0,out,sizeof(out),&moved)==kCCCallSequenceError);CHECK(CCCryptorRelease(ref)==0);
 CHECK(CCCryptorCreateWithMode(0,2,0,0,iv,key,16,NULL,0,0,0,&ref)==0);CHECK(CCCryptorUpdate(ref,plain,17,out,sizeof(out),&moved)==0&&moved==16);CHECK(CCCryptorFinal(ref,out,sizeof(out),&moved)==kCCAlignmentError);CHECK(CCCryptorUpdate(ref,NULL,0,out,sizeof(out),&moved)==kCCCallSequenceError);CHECK(CCCryptorRelease(ref)==0);
 unhex(vectors[3].iv,iv);unhex(vectors[3].cipher,cipher);memcpy(out,plain,64);CHECK(CCCryptorCreateWithMode(0,4,0,0,iv,key,16,NULL,0,0,2,&ref)==0);CHECK(CCCryptorUpdate(ref,out,64,out,64,&moved)==0&&moved==64&&!memcmp(out,cipher,64));CHECK(CCCryptorRelease(ref)==0);
 ref=(CCCryptorRef)123;CHECK(CCCryptorCreateWithMode(0,2,4,0,iv,key,16,NULL,0,0,0,&ref)==kCCUnimplemented&&ref==NULL);CHECK(CCCryptorCreateWithMode(0,2,0,0,iv,key,15,NULL,0,0,0,&ref)==kCCKeySizeError&&ref==NULL);CHECK(CCCryptorCreateWithMode(2,2,0,0,iv,key,16,NULL,0,0,0,&ref)==kCCParamError&&ref==NULL);CHECK(CCCryptorCreateWithMode(0,4,0,0,iv,key,16,NULL,0,0,1,&ref)==kCCUnimplemented&&ref==NULL);CHECK(CCCryptorRelease(NULL)==kCCParamError);
 CHECK(mine_host_cc_live_contexts()==0);printf("{\"checks\":%u,\"failures\":%u,\"nist_vectors\":7,\"encrypt_decrypt_cases\":14,\"live_contexts\":%llu,\"algorithm_backend\":\"OpenSSL EVP\",\"original_app_crypto_parameters_observed\":false}\n",checks,failures,(unsigned long long)mine_host_cc_live_contexts());return failures?1:0;
}
