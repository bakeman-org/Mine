/* SPDX-License-Identifier: MIT */
#include <mine/workspace_abi.h>
extern int mine_host_workspace_file(const char *, struct mine_workspace_info *);
extern int mine_host_workspace_icon(const char *, int, void **, size_t *);
extern int mine_host_workspace_open(const char *);
extern int mine_host_workspace_reveal(const char *const *, size_t);
extern int mine_host_workspace_trash(const char *);
extern int mine_host_workspace_trash_item(const char *, char **);
extern int mine_host_workspace_volumes(struct mine_workspace_volume **, size_t *);
extern int mine_host_workspace_eject(const char *, int);
extern void *mine_host_workspace_monitor_open(void);
extern unsigned mine_host_workspace_monitor_poll(void *);
extern int mine_host_workspace_monitor_take_unmount(void *, char **, char **);
extern void mine_host_workspace_monitor_close(void *);
extern void *mine_host_workspace_spaces_open(void);
extern int mine_host_workspace_spaces_fd(void *);
extern void mine_host_workspace_spaces_close(void *);
int mine_workspace_file(const char *p, struct mine_workspace_info *o) { return mine_host_workspace_file(p,o); }
int mine_workspace_icon(const char *v,int t,void **p,size_t *n) { return mine_host_workspace_icon(v,t,p,n); }
int mine_workspace_open(const char *s) { return mine_host_workspace_open(s); }
int mine_workspace_reveal(const char *const *v,size_t n) { return mine_host_workspace_reveal(v,n); }
int mine_workspace_trash(const char *p) { return mine_host_workspace_trash(p); }
int mine_workspace_trash_item(const char *p, char **result) { return mine_host_workspace_trash_item(p,result); }
int mine_workspace_volumes(struct mine_workspace_volume **v,size_t *n) { return mine_host_workspace_volumes(v,n); }
int mine_workspace_eject(const char *p,int force) { return mine_host_workspace_eject(p,force); }
void *mine_workspace_monitor_open(void) { return mine_host_workspace_monitor_open(); }
unsigned mine_workspace_monitor_poll(void *p) { return mine_host_workspace_monitor_poll(p); }
int mine_workspace_monitor_take_unmount(void *p,char **path,char **name) {
    return mine_host_workspace_monitor_take_unmount(p,path,name);
}
void mine_workspace_monitor_close(void *p) { mine_host_workspace_monitor_close(p); }
void *mine_workspace_spaces_open(void) { return mine_host_workspace_spaces_open(); }
int mine_workspace_spaces_fd(void *p) { return mine_host_workspace_spaces_fd(p); }
void mine_workspace_spaces_close(void *p) { mine_host_workspace_spaces_close(p); }
