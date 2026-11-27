// SPDX-License-Identifier: MIT -- OpenSSL EVP adapter; no custom cipher code.
#include "../../sdk/include/mine/crypto_abi.h"
#include "../../sdk/include/mine/crypto_digest.h"
#include <openssl/evp.h>
#include <openssl/err.h>
#include <openssl/crypto.h>
#include <algorithm>
#include <atomic>
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
namespace mine { namespace {
struct Failure {int status;};
void need(bool b,int status){if(!b)throw Failure{status};}
template<class F> int guard(F f)noexcept {try{f();return kCCSuccess;}catch(const Failure &e){return e.status;}catch(const std::bad_alloc &){return kCCMemoryFailure;}catch(...){return kCCUnspecifiedError;}}
struct CleansedBlock {unsigned char bytes[EVP_MAX_BLOCK_LENGTH]={};~CleansedBlock(){OPENSSL_cleanse(bytes,sizeof(bytes));}};
std::atomic<uint64_t> live{};
struct Context {
 EVP_CIPHER_CTX *evp=nullptr;std::mutex mutex;uint32_t operation,mode,padding;uint64_t input=0,output=0;bool finished=false;
 Context(){live++;}~Context(){EVP_CIPHER_CTX_free(evp);live--;}
 bool blocked()const{return mode==kCCModeECB||mode==kCCModeCBC;}
};
std::mutex registryMutex;std::unordered_map<uint64_t,std::shared_ptr<Context>> registry;uint64_t next=1;
std::shared_ptr<Context> lookup(uint64_t h){std::lock_guard lock(registryMutex);auto it=registry.find(h);need(it!=registry.end(),kCCParamError);return it->second;}
const EVP_CIPHER *cipher(uint32_t mode,size_t key) {
#define PICK(kind) return key==16?EVP_aes_128_##kind():key==24?EVP_aes_192_##kind():EVP_aes_256_##kind()
 switch(mode){case kCCModeECB:PICK(ecb);case kCCModeCBC:PICK(cbc);case kCCModeCFB:PICK(cfb128);case kCCModeCTR:PICK(ctr);case kCCModeOFB:PICK(ofb);default:throw Failure{kCCUnimplemented};}
#undef PICK
}
int create(const mine_cc_parameters *p,uint64_t *out) {
 if(out)*out=0;
 return guard([&]{need(out&&p&&p->struct_size==sizeof(*p)&&!p->reserved,kCCParamError);need(p->operation<=1&&p->key,kCCParamError);
  if(std::getenv("MINE_TRACE_COMMONCRYPTO"))std::fprintf(stderr,"mine: CommonCrypto create op=%u mode=%u alg=%u padding=%u key_bytes=%llu tweak_bytes=%llu rounds=%u options=%u\n",p->operation,p->mode,p->algorithm,p->padding,(unsigned long long)p->key_length,(unsigned long long)p->tweak_length,p->rounds,p->options);
  need(p->algorithm==0,kCCUnimplemented);need(p->key_length==16||p->key_length==24||p->key_length==32,kCCKeySizeError);
  need(!p->rounds&&!p->tweak&&!p->tweak_length,kCCUnimplemented);need(p->padding<=1,kCCParamError);
  need(p->mode==kCCModeCTR?p->options==kCCModeOptionCTR_BE:p->options==0,kCCUnimplemented);
  auto c=std::make_shared<Context>();c->operation=p->operation;c->mode=p->mode;c->padding=p->padding;
  need(c->blocked()||p->padding==0,kCCParamError);auto algorithm=cipher(p->mode,p->key_length);
  c->evp=EVP_CIPHER_CTX_new();need(c->evp,kCCMemoryFailure);unsigned char zeroIV[16]={};ERR_clear_error();
  need(EVP_CipherInit_ex(c->evp,algorithm,nullptr,(const unsigned char*)p->key,p->mode==kCCModeECB?nullptr:(p->iv?(const unsigned char*)p->iv:zeroIV),p->operation==kCCEncrypt)==1,kCCUnspecifiedError);
  need(EVP_CIPHER_CTX_set_padding(c->evp,p->padding)==1,kCCUnspecifiedError);
  std::lock_guard lock(registryMutex);need(next!=0,kCCOverflow);uint64_t h=next++;registry.emplace(h,std::move(c));*out=h;
 });
}
int update(uint64_t h,const void *input,size_t n,void *output,size_t capacity,size_t *moved){if(moved)*moved=0;
 return guard([&]{need(moved&&(!n||input),kCCParamError);auto c=lookup(h);std::lock_guard lock(c->mutex);need(!c->finished,kCCCallSequenceError);need(n<=UINT64_MAX-c->input,kCCOverflow);
  uint64_t total=c->input+n,expected=total;
  if(c->blocked()){expected=total/16*16;if(c->padding&&c->operation==kCCDecrypt)expected=total?((total-1)/16*16):0;}
  need(expected>=c->output&&expected-c->output<=SIZE_MAX,kCCOverflow);size_t required=expected-c->output;
  need(capacity>=required,kCCBufferTooSmall);need(!required||output,kCCParamError);
  // The public block-cipher API does not support in-place CBC/ECB. Streaming
  // modes admit exact in-place buffers; partial overlapping ranges are rejected.
  if(n&&required){uintptr_t a=(uintptr_t)input,b=(uintptr_t)output;need(a<=UINTPTR_MAX-n&&b<=UINTPTR_MAX-required,kCCParamError);bool overlap=a<b+required&&b<a+n;need(!overlap||(!c->blocked()&&a==b),kCCParamError);}
  if(!n)return;unsigned char scratch[EVP_MAX_BLOCK_LENGTH]={};auto *out=required?(unsigned char*)output:scratch;size_t position=0,written=0;ERR_clear_error();
  while(position<n){size_t part=std::min(n-position,size_t(INT_MAX-32));int emitted=0;need(EVP_CipherUpdate(c->evp,out+written,&emitted,(const unsigned char*)input+position,int(part))==1,kCCUnspecifiedError);need(emitted>=0&&size_t(emitted)<=required-written,kCCUnspecifiedError);position+=part;written+=emitted;}
  need(written==required,kCCUnspecifiedError);c->input=total;c->output+=written;*moved=written;
 });
}
int final(uint64_t h,void *output,size_t capacity,size_t *moved){if(moved)*moved=0;
 return guard([&]{need(moved,kCCParamError);auto c=lookup(h);std::lock_guard lock(c->mutex);need(!c->finished,kCCCallSequenceError);
  if(c->blocked()&&(!c->padding||c->operation==kCCDecrypt)&&c->input%16){c->finished=true;throw Failure{kCCAlignmentError};}
  std::unique_ptr<EVP_CIPHER_CTX,decltype(&EVP_CIPHER_CTX_free)> copy(EVP_CIPHER_CTX_new(),EVP_CIPHER_CTX_free);need(bool(copy),kCCMemoryFailure);need(EVP_CIPHER_CTX_copy(copy.get(),c->evp)==1,kCCUnspecifiedError);CleansedBlock block;auto *bytes=block.bytes;int count=0;ERR_clear_error();
  if(EVP_CipherFinal_ex(copy.get(),bytes,&count)!=1){c->finished=true;throw Failure{c->padding&&c->operation==kCCDecrypt?kCCDecodeError:kCCUnspecifiedError};}
  need(count>=0&&size_t(count)<=sizeof(block.bytes),kCCUnspecifiedError);need(capacity>=size_t(count),kCCBufferTooSmall);need(!count||output,kCCParamError);
  if(count)std::memcpy(output,bytes,count);c->output+=count;c->finished=true;*moved=count;
 });
}
int reset(uint64_t handle, const void *iv) {
    return guard([&] {
        auto context = lookup(handle);
        std::lock_guard lock(context->mutex);
        need(context->mode == kCCModeCBC || context->mode == kCCModeCTR, kCCUnimplemented);
        std::unique_ptr<EVP_CIPHER_CTX, decltype(&EVP_CIPHER_CTX_free)> next(
            EVP_CIPHER_CTX_new(), EVP_CIPHER_CTX_free);
        need(bool(next), kCCMemoryFailure);
        unsigned char zeroIV[16]{};
        const auto *newIV = iv ? static_cast<const unsigned char *>(iv) : zeroIV;
        ERR_clear_error();
        need(EVP_CIPHER_CTX_copy(next.get(), context->evp) == 1 &&
                 EVP_CipherInit_ex(next.get(), nullptr, nullptr, nullptr, newIV, -1) == 1,
             kCCUnspecifiedError);
        EVP_CIPHER_CTX_free(context->evp);
        context->evp = next.release();
        context->input = context->output = 0;
        context->finished = false;
    });
}
int release(uint64_t h){return guard([&]{std::shared_ptr<Context> value;{std::lock_guard lock(registryMutex);auto it=registry.find(h);need(it!=registry.end(),kCCParamError);value=std::move(it->second);registry.erase(it);}});}
uint64_t liveContexts(){return live.load();}
// Independent MIT SHA256 backend; reuse the already linked OpenSSL provider.
std::atomic<uint64_t> digestLive{};
struct DigestState {
 EVP_MD_CTX *evp=nullptr;std::mutex mutex;
 DigestState(){digestLive++;}
 ~DigestState(){EVP_MD_CTX_free(evp);digestLive--;}
};
std::mutex digestRegistryMutex;
std::unordered_map<uint64_t,std::shared_ptr<DigestState>> digestRegistry;
uint64_t digestNext=1;
std::shared_ptr<DigestState> digestLookup(uint64_t h){
 std::lock_guard lock(digestRegistryMutex);auto it=digestRegistry.find(h);
 need(it!=digestRegistry.end(),kCCParamError);return it->second;
}
void digestStore(std::shared_ptr<DigestState> c,uint64_t *out){
 std::lock_guard lock(digestRegistryMutex);need(digestNext!=0,kCCOverflow);
 uint64_t h=digestNext++;digestRegistry.emplace(h,std::move(c));*out=h;
}
int digestCreate(uint32_t algorithm,uint64_t *out){
 if(out)*out=0;
 return guard([&]{need(out,kCCParamError);need(algorithm==MINE_DIGEST_SHA256,kCCUnimplemented);
  auto c=std::make_shared<DigestState>();c->evp=EVP_MD_CTX_new();need(c->evp,kCCMemoryFailure);
  ERR_clear_error();need(EVP_DigestInit_ex(c->evp,EVP_sha256(),nullptr)==1,kCCUnspecifiedError);
  digestStore(std::move(c),out);
 });
}
int digestClone(uint64_t h,uint64_t *out){
 if(out)*out=0;
 return guard([&]{need(out,kCCParamError);auto original=digestLookup(h);std::lock_guard lock(original->mutex);
  auto c=std::make_shared<DigestState>();c->evp=EVP_MD_CTX_new();need(c->evp,kCCMemoryFailure);
  ERR_clear_error();need(EVP_MD_CTX_copy_ex(c->evp,original->evp)==1,kCCUnspecifiedError);
  digestStore(std::move(c),out);
 });
}
int digestUpdate(uint64_t h,const void *bytes,size_t count){
 return guard([&]{need(!count||bytes,kCCParamError);auto c=digestLookup(h);std::lock_guard lock(c->mutex);
  if(count){ERR_clear_error();need(EVP_DigestUpdate(c->evp,bytes,count)==1,kCCUnspecifiedError);}
 });
}
struct DigestOutput {unsigned char bytes[EVP_MAX_MD_SIZE]={};~DigestOutput(){OPENSSL_cleanse(bytes,sizeof(bytes));}};
int digestSnapshot(uint64_t h,void *bytes,size_t capacity,size_t *written){
 if(written)*written=0;
 return guard([&]{need(written,kCCParamError);need(capacity>=32,kCCBufferTooSmall);need(bytes,kCCParamError);
  auto c=digestLookup(h);std::lock_guard lock(c->mutex);
  std::unique_ptr<EVP_MD_CTX,decltype(&EVP_MD_CTX_free)> copy(EVP_MD_CTX_new(),EVP_MD_CTX_free);need(bool(copy),kCCMemoryFailure);
  ERR_clear_error();need(EVP_MD_CTX_copy_ex(copy.get(),c->evp)==1,kCCUnspecifiedError);
  DigestOutput output;unsigned int count=0;
  need(EVP_DigestFinal_ex(copy.get(),output.bytes,&count)==1&&count==32,kCCUnspecifiedError);
  std::memcpy(bytes,output.bytes,count);*written=count;
 });
}
int digestRelease(uint64_t h){
 return guard([&]{std::shared_ptr<DigestState> c;{std::lock_guard lock(digestRegistryMutex);
  auto it=digestRegistry.find(h);need(it!=digestRegistry.end(),kCCParamError);
  c=std::move(it->second);digestRegistry.erase(it);
 }});
}
uint64_t digestLiveContexts(){return digestLive.load();}

int sha256OneShot(const void *input, size_t length, unsigned char *output) {
    if ((length && !input) || !output) return 0;
    unsigned char digest[32];
    unsigned int size = 0;
    if (EVP_Digest(input ? input : "", length, digest, &size, EVP_sha256(), nullptr) != 1 || size != sizeof(digest))
        return 0;
    std::memcpy(output, digest, sizeof(digest));
    return 1;
}
} uintptr_t commoncrypto_symbol(const std::string &name){
#define ENTRY(s,f) if(name=="_mine_host_cc_" s)return reinterpret_cast<uintptr_t>(&f)
 ENTRY("sha256",sha256OneShot);
 ENTRY("create",create);ENTRY("update",update);ENTRY("final",final);ENTRY("reset",reset);ENTRY("release",release);ENTRY("live_contexts",liveContexts);
#undef ENTRY
#define DIGEST_ENTRY(s,f) if(name=="_mine_host_digest_" s)return reinterpret_cast<uintptr_t>(&f)
 DIGEST_ENTRY("create",digestCreate);DIGEST_ENTRY("clone",digestClone);DIGEST_ENTRY("update",digestUpdate);
 DIGEST_ENTRY("snapshot",digestSnapshot);DIGEST_ENTRY("release",digestRelease);DIGEST_ENTRY("live_contexts",digestLiveContexts);
#undef DIGEST_ENTRY
 return 0;
} }
