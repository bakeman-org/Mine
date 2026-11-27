/* SPDX-License-Identifier: MIT -- controlled shell commands and owned markers. */
#include <stdlib.h>
#include <stdio.h>
#include <unistd.h>
#include <sys/wait.h>
#include <signal.h>
#include <errno.h>
#include <string.h>
#include <pthread.h>
#include <crt_externs.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"system-command:%d %s\n",__LINE__,#x);exit(1);}}while(0)
static volatile sig_atomic_t handled;
static void interrupted(int signal){handled+=signal;}
static char ready[1024],done[1024];
static int peer_completed;
static void *peer(void *unused){
    (void)unused;
    for(unsigned i=0;i<3000 && access(ready,F_OK);i++)usleep(1000);
    if(access(ready,F_OK))return NULL;
    if(kill(getpid(),SIGINT)||kill(getpid(),SIGQUIT))return NULL;
    if(setenv("MINE_SYSTEM_PEER","changed",1))return NULL;
    if(strcmp(getenv("MINE_SYSTEM_PEER"),"changed"))return NULL;
    FILE *f=fopen(done,"w");if(!f)return NULL;
    if(fputs("done",f)<0||fclose(f))return NULL;
    peer_completed=1;return NULL;
}
int main(void){
    CHECK(system(NULL)!=0);
    for(unsigned i=0;i<5;i++){
        int code=(int[]){0,1,7,127,255}[i];char command[40];snprintf(command,sizeof(command),"exit %d",code);
        int status=system(command);CHECK(status>=0);CHECK(WIFEXITED(status));CHECK(WEXITSTATUS(status)==code);
    }
    int status=system("kill -USR1 $$");CHECK(WIFSIGNALED(status)&&WTERMSIG(status)==SIGUSR1);
    status=system("kill -TERM $$");CHECK(WIFSIGNALED(status)&&WTERMSIG(status)==SIGTERM);
    status=system("mine_owned_system_nonexistent_command_91c4 2>/dev/null");CHECK(WIFEXITED(status)&&WEXITSTATUS(status)==127);
    CHECK(system("false; true")==0);CHECK(WEXITSTATUS(system("true; false"))==1);
    CHECK(!setenv("MINE_SYSTEM_VALUE","owned-with-space value",1));CHECK(system("test \"$MINE_SYSTEM_VALUE\" = 'owned-with-space value'")==0);
    char **old=*_NSGetEnviron();char replacement[]="MINE_SYSTEM_VALUE=replaced-CRT";char *environment[]={replacement,NULL};*_NSGetEnviron()=environment;
    CHECK(system("test \"$MINE_SYSTEM_VALUE\" = replaced-CRT")==0);*_NSGetEnviron()=old;
    // system must reap only its own shell, leaving another child's status.
    FILE *other=popen("printf '%s\\n' $$; exit 9","r");CHECK(other);long pid=0;CHECK(fscanf(other,"%ld",&pid)==1&&pid>0);CHECK(!system("exit 0"));
    CHECK(waitpid((pid_t)pid,&status,0)==pid);CHECK(WIFEXITED(status)&&WEXITSTATUS(status)==9);errno=0;CHECK(pclose(other)==-1&&errno==ECHILD);
    struct sigaction action={0},priorInt={0},priorQuit={0};action.sa_handler=interrupted;CHECK(!sigemptyset(&action.sa_mask));CHECK(!sigaction(SIGINT,&action,&priorInt));CHECK(!sigaction(SIGQUIT,&action,&priorQuit));
    char folder[]="/tmp/mine-system-command-XXXXXX";CHECK(mkdtemp(folder));snprintf(ready,sizeof(ready),"%s/ready",folder);snprintf(done,sizeof(done),"%s/done",folder);
    char command[4096];snprintf(command,sizeof(command),"printf ready > '%s'; n=0; while [ ! -e '%s' ]; do n=$((n+1)); [ $n -gt 100 ] && exit 31; sleep 0.01; done; exit 0",ready,done);
    pthread_t worker;CHECK(!pthread_create(&worker,NULL,peer,NULL));status=system(command);CHECK(!pthread_join(worker,NULL));CHECK(status==0&&peer_completed);CHECK(!handled);
    struct sigaction after={0};CHECK(!sigaction(SIGINT,NULL,&after)&&after.sa_handler==interrupted);CHECK(!sigaction(SIGQUIT,NULL,&after)&&after.sa_handler==interrupted);
    CHECK(!sigaction(SIGINT,&priorInt,NULL));CHECK(!sigaction(SIGQUIT,&priorQuit,NULL));CHECK(!unlink(ready));CHECK(!unlink(done));CHECK(!rmdir(folder));
    errno=0;CHECK(waitpid(-1,NULL,WNOHANG)==-1&&errno==ECHILD);
    printf("system-command:%u checks shell status signals CRT environment concurrent progress and child ownership\n",checks);return 0;
}
