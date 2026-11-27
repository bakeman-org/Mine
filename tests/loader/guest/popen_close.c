/* SPDX-License-Identifier: MIT -- owned shell fixtures, real FILE/wait/locale ownership. */
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <string.h>
#include <errno.h>
#include <signal.h>
#include <sys/wait.h>
#include <fcntl.h>
#include <wchar.h>
#include <locale.h>
#include <xlocale.h>
#include <crt_externs.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"popen-close:%d %s errno=%d\n",__LINE__,#x,errno);exit(1);}}while(0)
static void exited(int status,int code){CHECK(status>=0&&WIFEXITED(status)&&WEXITSTATUS(status)==code);}
int main(void){
 FILE *f=popen("printf '12x 34' ; exit 7","r");CHECK(f);int fd=fileno(f);CHECK(fd>=0);int n=0;CHECK(fscanf(f,"%d",&n)==1&&n==12&&fgetc(f)=='x');CHECK(fscanf(f,"%d",&n)==1&&n==34);CHECK(fgetc(f)==EOF&&feof(f));errno=73;exited(pclose(f),7);CHECK(errno==73);errno=0;CHECK(fcntl(fd,F_GETFD)==-1&&errno==EBADF);
 f=popen("printf 'A\\000B'","r");CHECK(f);unsigned char bytes[4]={9,9,9,9};CHECK(fread(bytes,1,3,f)==3&&bytes[0]=='A'&&bytes[1]==0&&bytes[2]=='B'&&bytes[3]==9);exited(pclose(f),0);
 char directory[]="/tmp/mine-popen-XXXXXX";CHECK(mkdtemp(directory));char path[200],command[512];CHECK(snprintf(path,sizeof(path),"%s/result",directory)>0);CHECK(snprintf(command,sizeof(command),"IFS= read -r value; printf '%%s' \"$value\" > '%s'; exit 9",path)>0);
 f=popen(command,"w");CHECK(f);CHECK(fprintf(f,"owned input\n")==12);exited(pclose(f),9);f=fopen(path,"r");CHECK(f);char text[32]={0};CHECK(fread(text,1,31,f)==11&&!strcmp(text,"owned input"));CHECK(!fclose(f));CHECK(!unlink(path));CHECK(!rmdir(directory));
 locale_t fileUtf8=newlocale(LC_ALL_MASK,"C.UTF-8",NULL),fileC=newlocale(LC_ALL_MASK,"C",NULL);CHECK(fileUtf8&&fileC);locale_t fileOld=uselocale(fileUtf8);CHECK(fileOld);
 f=tmpfile();CHECK(f);CHECK(fwide(f,1)>0);CHECK(uselocale(fileC)==fileUtf8);CHECK(fputwc(0x4e2d,f)==0x4e2d);errno=0;CHECK(pclose(f)==-1&&errno==EINVAL);CHECK(fwide(f,0)>0&&fputwc(0x4e2d,f)==0x4e2d);CHECK(!fclose(f));CHECK(uselocale(fileOld)==fileC);CHECK(!freelocale(fileUtf8)&&!freelocale(fileC));
 errno=0;CHECK(!popen("exit 0","r+")&&errno==EINVAL);errno=0;CHECK(!popen("exit 0","")&&errno==EINVAL);errno=0;CHECK(pclose(NULL)==-1&&errno==EBADF);
 f=popen("kill -USR1 $$","r");CHECK(f);int status=pclose(f);CHECK(WIFSIGNALED(status)&&WTERMSIG(status)==SIGUSR1);
 // fclose(pipe) closes and reaps once, but returns stream-close status.
 f=popen("exit 11","r");CHECK(f);CHECK(!fclose(f));errno=0;CHECK(waitpid(-1,NULL,WNOHANG)==-1&&errno==ECHILD);
 // If this exact child was already waited, pclose still consumes/closes FILE.
 f=popen("printf '%s\\n' $$; exit 5","r");CHECK(f);long pid=0;CHECK(fscanf(f,"%ld",&pid)==1&&pid>0);CHECK(waitpid((pid_t)pid,&status,0)==pid);exited(status,5);fd=fileno(f);errno=0;CHECK(pclose(f)==-1&&errno==ECHILD);CHECK(fcntl(fd,F_GETFD)==-1&&errno==EBADF);
 // The authoritative CRT environment can be replaced without setenv.
 char ***slot=_NSGetEnviron();char **saved=*slot;char variable[]="MINE_POPEN_OWNED=from-crt";char pathvar[]="PATH=/usr/bin:/bin";char *replacement[]={variable,pathvar,NULL};*slot=replacement;
 f=popen("printf '%s' \"$MINE_POPEN_OWNED\"","r");CHECK(f);memset(text,0,sizeof(text));CHECK(fread(text,1,31,f)==8&&!strcmp(text,"from-crt"));exited(pclose(f),0);*slot=saved;
 // Exercise per-FILE locale acquisition and release on a real process pipe.
 locale_t utf8=newlocale(LC_ALL_MASK,"C.UTF-8",NULL);CHECK(utf8);locale_t old=uselocale(utf8);CHECK(old);f=popen("printf '\\344\\270\\255'","r");CHECK(f);CHECK(fgetwc(f)==0x4e2d&&fwide(f,0)>0);exited(pclose(f),0);CHECK(uselocale(old)==utf8);CHECK(!freelocale(utf8));
 FILE *pipes[4];for(int i=0;i<4;i++){pipes[i]=popen("printf concurrent","r");CHECK(pipes[i]);}for(int i=3;i>=0;i--){memset(text,0,sizeof(text));CHECK(fread(text,1,31,pipes[i])==10&&!strcmp(text,"concurrent"));exited(pclose(pipes[i]),0);}
 errno=0;CHECK(waitpid(-1,NULL,WNOHANG)==-1&&errno==ECHILD);
 printf("popen-close:%u checks real read/write FILE shell status signals environment locale invalid-stream close and reap passed\n",checks);return 0;
}
