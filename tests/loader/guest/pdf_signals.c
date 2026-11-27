/* SPDX-License-Identifier: MIT -- internal PDF helpers survive guest child reapers. */
#include <mine/pdf_abi.h>
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
#define CHECK(x) do { if (!(x)) { \
    fprintf(stderr,"pdf-signals:%d: %s\n",__LINE__,#x);abort(); \
} } while (0)
static volatile sig_atomic_t notifications;
static void reap(int signal) {
    (void)signal;
    int saved = errno;
    ++notifications;
    while (waitpid(-1, NULL, WNOHANG) > 0) {}
    errno = saved;
}
static size_t document(char *data, size_t capacity) {
    const char *objects[] = {
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 2 2] /Contents 4 0 R >>",
        "<< /Length 22 >>\nstream\n1 0 0 rg 0 0 2 2 re f\nendstream"
    };
    size_t offsets[4], used = (size_t)snprintf(data,capacity,"%%PDF-1.4\n");
    for (unsigned i=0; i<4; ++i) {
        offsets[i]=used;
        used+=(size_t)snprintf(data+used,capacity-used,"%u 0 obj\n%s\nendobj\n",i+1,objects[i]);
    }
    size_t xref=used;
    used+=(size_t)snprintf(data+used,capacity-used,"xref\n0 5\n0000000000 65535 f \n");
    for (unsigned i=0; i<4; ++i)
        used+=(size_t)snprintf(data+used,capacity-used,"%010lu 00000 n \n",(unsigned long)offsets[i]);
    used+=(size_t)snprintf(data+used,capacity-used,
        "trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n%lu\n%%%%EOF\n",(unsigned long)xref);
    CHECK(used<capacity);
    return used;
}
int main(void) {
    char pdf[2048];
    size_t length=document(pdf,sizeof(pdf));
    struct sigaction original;
    CHECK(!sigaction(SIGCHLD,NULL,&original));
    for (int mode=0; mode<4; ++mode) {
        struct sigaction action={0};
        action.sa_handler=mode==1 ? SIG_IGN : mode==3 ? reap : SIG_DFL;
        action.sa_flags=mode==2 ? SA_NOCLDWAIT : 0;
        CHECK(!sigaction(SIGCHLD,&action,NULL));
        for (int round=0; round<8; ++round) {
            struct mine_pdf_info info;
            int fd=mine_pdf_open(pdf,length,&info);
            CHECK(fd>=0 && info.pages==1 && info.boxes[1][2]==2 && info.boxes[1][3]==2);
            CHECK(!mine_pdf_info_for_page(fd,0,&info));
            uint32_t pixels[16]={0};
            CHECK(!mine_pdf_raster(fd,0,4,4,pixels));
            for (unsigned i=0; i<16; ++i) CHECK(pixels[i]==UINT32_C(0xffff0000));
            CHECK(mine_pdf_info_for_page(fd,1,&info)==-1);
            if (!round) {
                size_t text_length = 1;
                int text = mine_pdf_text(fd, -1, 1024, &text_length);
                CHECK(text >= 0 && text_length == 0);
                CHECK(!close(text));
                CHECK(mine_pdf_text(fd, 1, 1024, &text_length) == -1);
            }
            mine_pdf_close(fd);
            if (!round) CHECK(mine_pdf_open("%PDF-1.4\nbroken",15,&info)==-1);
        }
        struct sigaction current;
        CHECK(!sigaction(SIGCHLD,NULL,&current));
        CHECK(current.sa_handler==action.sa_handler && current.sa_flags==action.sa_flags);
    }
    CHECK(notifications>0);
    CHECK(!sigaction(SIGCHLD,&original,NULL));
    puts("pdf-signals:32 real renders; ignored/no-wait/reaped children; malformed/page errors preserved");
    return 0;
}
