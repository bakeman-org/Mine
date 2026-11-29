static char *mine_terminfo_strings[4096];

struct MineTerminfo {
    unsigned char padding[32];
    char **strings;
};

static struct MineTerminfo mine_terminfo = {{0}, mine_terminfo_strings};

void *cur_term = &mine_terminfo;

int setupterm(char *term, int fd, int *errret)
{
    (void)term;
    (void)fd;
    if (errret)
        *errret = 1;
    return 0;
}
