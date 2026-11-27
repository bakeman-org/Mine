/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <fcntl.h>
#include <locale.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <xlocale.h>
static void *writer(void *argument) {
    FILE *file = argument;
    for (int i = 0; i < 30; ++i) {
        flockfile(file);
        if (ftrylockfile(file))
            return (void *)1;
        if (fputs("ab", file) == EOF || putc_unlocked('c', file) != 'c')
            return (void *)2;
        funlockfile(file);
        funlockfile(file);
    }
    return NULL;
}
int main(void) {
    FILE *file = tmpfile();
    char buffer[1024], text[64];
    struct stat info;
    if (!file || fwide(file, 0) || setvbuf(file, buffer, _IOFBF, sizeof(buffer)) ||
        fwrite("hello\n", 1, 6, file) != 6 || fstat(fileno(file), &info) || info.st_size)
        return 1;
    if (fflush(file) || fstat(fileno(file), &info) || info.st_size != 6 || ftell(file) != 6 ||
        fseek(file, 0, SEEK_SET) || fgetc(file) != 'h' || ungetc('H', file) != 'H' ||
        ftello(file) != 0 || !fgets(text, sizeof(text), file) || strcmp(text, "Hello\n"))
        return 2;
    fpos_t position;
    if (fgetpos(file, &position) || position != 6 || getc(file) != EOF || !feof(file) ||
        ferror(file) || ungetc('!', file) != '!' || feof(file) || getc_unlocked(file) != '!' ||
        fsetpos(file, &position) || __swbuf('x', file) != 'x' || fflush(file))
        return 3;
    rewind(file);
    if (feof(file) || __srget(file) != 'h' || fwide(file, 1) >= 0)
        return 4;
    int fd = dup(fileno(file));
    FILE *alias = fdopen(fd, "r+");
    if (!alias || fclose(alias) || fcntl(fd, F_GETFD) != -1 || errno != EBADF || fdopen(-1, "r") ||
        errno != EBADF || fclose(file))
        return 5;
    locale_t utf8 = newlocale(LC_ALL_MASK, "C.UTF-8", NULL);
    FILE *wide = tmpfile();
    if (!utf8 || !wide || uselocale(utf8) != LC_GLOBAL_LOCALE || fwide(wide, 1) != 1 ||
        uselocale(LC_GLOBAL_LOCALE) != utf8 || freelocale(utf8))
        return 6;
    // Wide orientation captures its own locale even after the caller frees theirs.
    if (fputwc(0x4e2d, wide) != 0x4e2d || putwc(0x1f600, wide) != 0x1f600 || fflush(wide))
        return 7;
    rewind(wide);
    if (getwc(wide) != 0x4e2d || ungetwc(0xe9, wide) != 0xe9 || fgetwc(wide) != 0xe9 ||
        fgetwc(wide) != 0x1f600 || fgetwc(wide) != WEOF || !feof(wide) || ferror(wide))
        return 8;
    if (fputwc(0xd800, wide) != WEOF || errno != EILSEQ || !ferror(wide))
        return 9;
    clearerr(wide);
    if (ferror(wide) || fclose(wide))
        return 10;
    FILE *shared = tmpfile();
    pthread_t threads[4];
    if (!shared)
        return 11;
    for (int i = 0; i < 4; ++i)
        if (pthread_create(&threads[i], NULL, writer, shared))
            return 12;
    for (int i = 0; i < 4; ++i) {
        void *result;
        if (pthread_join(threads[i], &result) || result)
            return 13;
    }
    rewind(shared);
    for (int i = 0; i < 120; ++i)
        if (fread(text, 1, 3, shared) != 3 || memcmp(text, "abc", 3))
            return 14;
    if (fgetc(shared) != EOF || !feof(shared) || fclose(shared))
        return 15;
    FILE *lines = tmpfile();
    char large[4097];
    memset(large, 'x', sizeof(large));
    large[sizeof(large) - 1] = '\n';
    if (!lines || fwrite(large, 1, sizeof(large), lines) != sizeof(large) ||
        fwrite("a\0b:end", 1, 7, lines) != 7)
        return 16;
    rewind(lines);
    char *line = NULL;
    size_t capacity = 0;
    if (getline(&line, &capacity, lines) != sizeof(large) || capacity <= sizeof(large) ||
        memcmp(line, large, sizeof(large)) || line[sizeof(large)] ||
        getdelim(&line, &capacity, ':', lines) != 4 || memcmp(line, "a\0b:\0", 5) ||
        getline(&line, &capacity, lines) != 3 || strcmp(line, "end") ||
        getline(&line, &capacity, lines) != -1 || !feof(lines) || ferror(lines))
        return 17;
    errno = 0;
    if (getline(NULL, &capacity, lines) != -1 || errno != EINVAL)
        return 18;
    free(line);
    fclose(lines);
    puts("streams:buffering positioning eof ungetc wide-locale recursive-locks");
    return 0;
}
