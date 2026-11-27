/* SPDX-License-Identifier: MIT -- CUPS client transport over the same source-built
 * Mbed TLS library and system trust store that Mine uses in its curl client. */
#include "cups-private.h"
#include <mbedtls/ssl.h>
#include <mbedtls/pem.h>
#include <mbedtls/entropy.h>
#include <mbedtls/ctr_drbg.h>
#include <mbedtls/sha256.h>
#include <mbedtls/x509_crt.h>
#include <arpa/inet.h>
#include <errno.h>
#include <poll.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

typedef struct {
    mbedtls_ssl_context ssl;
    mbedtls_ssl_config config;
    int *cipherSuites;
    mbedtls_x509_crt roots;
    mbedtls_entropy_context entropy;
    mbedtls_ctr_drbg_context rng;
} transport;
static _Atomic unsigned tlsOptions;
static int loadRoots(mbedtls_x509_crt *roots) {
    const char *file=getenv("SSL_CERT_FILE");
    return mbedtls_x509_crt_parse_file(roots,file && *file ? file : "/etc/ssl/certs/ca-certificates.crt");
}
static void destroy(transport *t) {
    if(!t)return;mbedtls_ssl_free(&t->ssl);mbedtls_ssl_config_free(&t->config);
    mbedtls_x509_crt_free(&t->roots);mbedtls_ctr_drbg_free(&t->rng);mbedtls_entropy_free(&t->entropy);free(t->cipherSuites);free(t);
}
static int input(void *ctx,unsigned char *data,size_t n) {
    int fd=*(int *)ctx;ssize_t got=recv(fd,data,n,0);
    return got>=0 ? (int)got : errno==EAGAIN || errno==EINTR ? MBEDTLS_ERR_SSL_WANT_READ : MBEDTLS_ERR_SSL_INTERNAL_ERROR;
}
static int output(void *ctx,const unsigned char *data,size_t n) {
    int fd=*(int *)ctx;ssize_t got=send(fd,data,n,0);
    return got>=0 ? (int)got : errno==EAGAIN || errno==EINTR ? MBEDTLS_ERR_SSL_WANT_WRITE : MBEDTLS_ERR_SSL_INTERNAL_ERROR;
}
static int waitIO(http_t *http,int result) {
    struct pollfd watch={http->fd,result==MBEDTLS_ERR_SSL_WANT_READ ? POLLIN:POLLOUT,0};
    int timeout=http->wait_value>0?http->wait_value:30000;
    for(;;) {
        int ready=poll(&watch,1,timeout);
        if(ready>0)return 0;
        if(ready<0&&errno==EINTR)continue;
        if(!ready && http->timeout_cb && http->timeout_cb(http,http->timeout_data))continue;
        if(!ready)errno=ETIMEDOUT;return -1;
    }
}
void _httpTLSInitialize(void) {}
void _httpTLSSetOptions(int flags,int minimum,int maximum) {
    unsigned option=(unsigned)(minimum&7)|((unsigned)(maximum&7)<<4)|((unsigned)(flags&127)<<8)|0x10000;
    if(flags&_HTTP_TLS_SET_DEFAULT){unsigned previous=0;atomic_compare_exchange_strong(&tlsOptions,&previous,option);}
    else atomic_store(&tlsOptions,option);
}
int _httpTLSStart(http_t *http) {
    if(!http || http->mode!=_HTTP_MODE_CLIENT){errno=ENOTSUP;return -1;}
    if(http->tls)return 0;
    transport *t=calloc(1,sizeof(*t));if(!t){errno=ENOMEM;return -1;}
    mbedtls_ssl_init(&t->ssl);mbedtls_ssl_config_init(&t->config);mbedtls_x509_crt_init(&t->roots);
    mbedtls_entropy_init(&t->entropy);mbedtls_ctr_drbg_init(&t->rng);
    const unsigned char label[]="Mine libcups";
    if(mbedtls_ctr_drbg_seed(&t->rng,mbedtls_entropy_func,&t->entropy,label,sizeof(label)-1) ||
       loadRoots(&t->roots)<0 || mbedtls_ssl_config_defaults(&t->config,MBEDTLS_SSL_IS_CLIENT,MBEDTLS_SSL_TRANSPORT_STREAM,MBEDTLS_SSL_PRESET_DEFAULT))goto fail;
    unsigned choice=atomic_load(&tlsOptions),min=choice&7u,max=(choice>>4)&7u;
    if(choice && (max<_HTTP_TLS_1_2||min>max))goto fail;
    mbedtls_ssl_conf_min_tls_version(&t->config,min>=_HTTP_TLS_1_3?MBEDTLS_SSL_VERSION_TLS1_3:MBEDTLS_SSL_VERSION_TLS1_2);
    if(choice && max==_HTTP_TLS_1_2)mbedtls_ssl_conf_max_tls_version(&t->config,MBEDTLS_SSL_VERSION_TLS1_2);
    unsigned flags=(choice>>8)&127u;
    const int *suites=mbedtls_ssl_list_ciphersuites();
    size_t count=0,allowed=0;
    while(suites[count])++count;
    t->cipherSuites=calloc(count+1,sizeof(*t->cipherSuites));
    if(!t->cipherSuites)goto fail;
    for(size_t i=0;i<count;++i) {
        const char *name=mbedtls_ssl_get_ciphersuite_name(suites[i]);
        if(!name || ((flags&_HTTP_TLS_DENY_CBC) && strstr(name,"-CBC-")) ||
           (!(flags&_HTTP_TLS_ALLOW_DH) && (strstr(name,"-DHE-") || strstr(name,"-DH-"))) ||
           (!(flags&_HTTP_TLS_ALLOW_RC4) && strstr(name,"-RC4-")))continue;
        t->cipherSuites[allowed++]=suites[i];
    }
    if(!allowed)goto fail;
    mbedtls_ssl_conf_ciphersuites(&t->config,t->cipherSuites);
    mbedtls_ssl_conf_rng(&t->config,mbedtls_ctr_drbg_random,&t->rng);
    mbedtls_ssl_conf_ca_chain(&t->config,&t->roots,NULL);
    mbedtls_ssl_conf_authmode(&t->config,MBEDTLS_SSL_VERIFY_REQUIRED);
    char name[sizeof(http->hostname)];strlcpy(name,http->hostname,sizeof(name));
    size_t len=strlen(name);
    if(len && name[len-1]=='.')name[--len]=0;
    if(name[0]=='[' && len>2 && name[len-1]==']'){memmove(name,name+1,len-2);name[len-2]=0;}
    if(!name[0] || mbedtls_ssl_setup(&t->ssl,&t->config) || mbedtls_ssl_set_hostname(&t->ssl,name))goto fail;
    mbedtls_ssl_set_bio(&t->ssl,&http->fd,output,input,NULL);
    int result;
    while((result=mbedtls_ssl_handshake(&t->ssl))==MBEDTLS_ERR_SSL_WANT_READ||result==MBEDTLS_ERR_SSL_WANT_WRITE)
        if(waitIO(http,result))goto fail;
    if(result || mbedtls_ssl_get_verify_result(&t->ssl))goto fail;
    http->tls=t;return 0;
fail:
    destroy(t);_cupsSetError(IPP_STATUS_ERROR_CUPS_PKI,"TLS handshake or peer verification failed",0);
    if(!errno)errno=EACCES;return -1;
}
size_t _httpTLSPending(http_t *http) {return http && http->tls ? mbedtls_ssl_get_bytes_avail(&((transport *)http->tls)->ssl):0;}
static int translate(int status) {
    if(status>=0)return status;
    if(status==MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY)return 0;
    errno=(status==MBEDTLS_ERR_SSL_WANT_READ || status==MBEDTLS_ERR_SSL_WANT_WRITE)?EAGAIN:EIO;return -1;
}
int _httpTLSRead(http_t *http,char *buf,int n) {return translate(mbedtls_ssl_read(&((transport *)http->tls)->ssl,(unsigned char*)buf,n));}
int _httpTLSWrite(http_t *http,const char *buf,int n) {return translate(mbedtls_ssl_write(&((transport *)http->tls)->ssl,(const unsigned char*)buf,n));}
void _httpTLSStop(http_t *http){
    if(http && http->tls){transport *t=http->tls;http->tls=NULL;mbedtls_ssl_close_notify(&t->ssl);destroy(t);}
}
int httpCopyCredentials(http_t *http,cups_array_t **out) {
    if(!out)return -1;*out=NULL;
    if(!http||!http->tls)return -1;
    const mbedtls_x509_crt *cert=mbedtls_ssl_get_peer_cert(&((transport*)http->tls)->ssl);
    if(!cert)return -1;
    cups_array_t *chain=cupsArrayNew(NULL,NULL);if(!chain)return -1;
    for(;cert;cert=cert->next)if(httpAddCredential(chain,cert->raw.p,cert->raw.len)){httpFreeCredentials(chain);return -1;}
    *out=chain;return 0;
}
static int parse(cups_array_t *credentials,mbedtls_x509_crt *chain) {
    int count=cupsArrayCount(credentials);if(count<=0)return -1;
    for(int i=0;i<count;i++) {
        http_credential_t *entry=cupsArrayIndex(credentials,i);
        if(!entry||mbedtls_x509_crt_parse_der(chain,entry->data,entry->datalen))return -1;
    }
    return 0;
}
http_tls_credentials_t _httpCreateCredentials(cups_array_t *credentials){
    mbedtls_x509_crt *chain=calloc(1,sizeof(*chain));if(!chain)return NULL;
    mbedtls_x509_crt_init(chain);if(parse(credentials,chain)){mbedtls_x509_crt_free(chain);free(chain);return NULL;}return chain;
}
void _httpFreeCredentials(http_tls_credentials_t credentials){if(credentials){mbedtls_x509_crt_free(credentials);free(credentials);}}
static uint32_t verify(cups_array_t *credentials,const char *name) {
    mbedtls_x509_crt peer,roots;mbedtls_x509_crt_init(&peer);mbedtls_x509_crt_init(&roots);uint32_t flags=UINT32_MAX;
    if(name&&*name&&!parse(credentials,&peer)&&loadRoots(&roots)>=0)mbedtls_x509_crt_verify(&peer,&roots,NULL,name,&flags,NULL,NULL);
    mbedtls_x509_crt_free(&peer);mbedtls_x509_crt_free(&roots);return flags;
}
int httpCredentialsAreValidForName(cups_array_t *credentials,const char *name) {
    uint32_t flags=verify(credentials,name);return flags!=UINT32_MAX && !(flags&MBEDTLS_X509_BADCERT_CN_MISMATCH);
}
http_trust_t httpCredentialsGetTrust(cups_array_t *credentials,const char *name) {
    uint32_t flags=verify(credentials,name);return !flags?HTTP_TRUST_OK:flags!=UINT32_MAX&&(flags&MBEDTLS_X509_BADCERT_EXPIRED)?HTTP_TRUST_EXPIRED:HTTP_TRUST_INVALID;
}
time_t httpCredentialsGetExpiration(cups_array_t *credentials) {
    mbedtls_x509_crt parsed;mbedtls_x509_crt_init(&parsed);time_t expires=0;
    if(!parse(credentials,&parsed)) {
        mbedtls_x509_time t=parsed.valid_to;
        struct tm date={.tm_year=t.year-1900,.tm_mon=t.mon-1,.tm_mday=t.day,.tm_hour=t.hour,.tm_min=t.min,.tm_sec=t.sec};
        expires=timegm(&date);
    }
    mbedtls_x509_crt_free(&parsed);return expires;
}
size_t httpCredentialsString(cups_array_t *credentials,char *out,size_t n) {
    if(!out||!n)return 0;*out=0;mbedtls_x509_crt cert;mbedtls_x509_crt_init(&cert);int length=-1;
    if(!parse(credentials,&cert))length=mbedtls_x509_dn_gets(out,n,&cert.subject);
    mbedtls_x509_crt_free(&cert);return length<0?0:(size_t)length;
}
static int credentialFile(const char *dir,const char *name,char *out,size_t cap) {
    if(!name||!*name||strspn(name,"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_:")!=strlen(name))return -1;
    const char *base=dir?dir:"/etc/cups/ssl";
    int n=snprintf(out,cap,"%s/%s.crt",base,name);return n<0 || (size_t)n>=cap?-1:0;
}
int httpLoadCredentials(const char *dir,cups_array_t **out,const char *name){
    if(!out)return -1;*out=NULL;char path[1024];if(credentialFile(dir,name,path,sizeof(path)))return -1;
    mbedtls_x509_crt chain;mbedtls_x509_crt_init(&chain);
    cups_array_t *items=NULL;
    if(!mbedtls_x509_crt_parse_file(&chain,path)){
        items=cupsArrayNew(NULL,NULL);
        for(mbedtls_x509_crt *cert=&chain;items && cert;cert=cert->next)if(httpAddCredential(items,cert->raw.p,cert->raw.len)){httpFreeCredentials(items);items=NULL;}
    }
    mbedtls_x509_crt_free(&chain);*out=items;return items?0:-1;
}
int httpSaveCredentials(const char *dir,cups_array_t *credentials,const char *name){
    char path[1024],stage[1040];if(credentialFile(dir,name,path,sizeof(path)))return -1;
    mbedtls_x509_crt parsed;mbedtls_x509_crt_init(&parsed);
    if(parse(credentials,&parsed)){mbedtls_x509_crt_free(&parsed);return -1;}
    mbedtls_x509_crt_free(&parsed);
    snprintf(stage,sizeof(stage),"%s.XXXXXX",path);int fd=mkstemp(stage);if(fd<0)return -1;FILE *file=fdopen(fd,"wb");
    int success=file!=NULL;
    if(!file)close(fd);
    for(int i=0;success && i<cupsArrayCount(credentials);i++){
        http_credential_t *entry=cupsArrayIndex(credentials,i);size_t bytes=0;
        const char *begin="-----BEGIN CERTIFICATE-----\n",*end="-----END CERTIFICATE-----\n";
        mbedtls_pem_write_buffer(begin,end,entry->data,entry->datalen,NULL,0,&bytes);
        unsigned char *pem=malloc(bytes);success=pem&&bytes&&
            !mbedtls_pem_write_buffer(begin,end,entry->data,entry->datalen,pem,bytes,&bytes) &&
            fwrite(pem,1,bytes-1,file)==bytes-1;free(pem);
    }
    if(file && fclose(file))success=0;
    if(success && rename(stage,path)==0)return 0;
    unlink(stage);return -1;
}
/* Mine distributes the CUPS client library. Server-side key provisioning requires a print daemon. */
int cupsSetServerCredentials(const char *path,const char *name,int create){
    (void)path;(void)name;(void)create;errno=ENOTSUP;return 0;
}
int cupsMakeServerCredentials(const char *path,const char *name,int count,const char **names,time_t expiration){
    (void)path;(void)name;(void)count;(void)names;(void)expiration;errno=ENOTSUP;return 0;
}
