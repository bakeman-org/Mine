/* SPDX-License-Identifier: MIT -- typed ordinary System digest forwarding. */
#include <mine/crypto_digest.h>
int mine_crypto_digest_create(uint32_t a,uint64_t *h){return mine_host_digest_create(a,h);}
int mine_crypto_digest_clone(uint64_t h,uint64_t *c){return mine_host_digest_clone(h,c);}
int mine_crypto_digest_update(uint64_t h,const void *b,size_t n){return mine_host_digest_update(h,b,n);}
int mine_crypto_digest_snapshot(uint64_t h,void *b,size_t n,size_t *w){return mine_host_digest_snapshot(h,b,n,w);}
int mine_crypto_digest_release(uint64_t h){return mine_host_digest_release(h);}
uint64_t mine_crypto_digest_live_contexts(void){return mine_host_digest_live_contexts();}
