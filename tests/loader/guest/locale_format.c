/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <locale.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <xlocale.h>
int main(void) {
    locale_t utf8 = newlocale(LC_ALL_MASK, "C.UTF-8", NULL);
    char text[128], *allocated = NULL;
    wchar_t wide[128];
    if (!utf8 || snprintf_l(text, sizeof(text), utf8, "%ls %.3Lf", L"\u4e2d", 1.25L) != 9 ||
        strcmp(text, "\xe4\xb8\xad 1.250") || MB_CUR_MAX != 1)
        return 1;
    if (asprintf_l(&allocated, LC_C_LOCALE, "%d %s %.2f", -42, "words", 1.5) != 14 ||
        strcmp(allocated, "-42 words 1.50"))
        return 2;
    int number, consumed = -1;
    double real;
    long double extended;
    char word[16];
    wchar_t character;
    if (sscanf(allocated, "%d %15s %lf%n", &number, word, &real, &consumed) != 3 || number != -42 ||
        strcmp(word, "words") || real != 1.5 || consumed != 14)
        return 3;
    free(allocated);
    if (sscanf_l("\xe4\xb8\xad 1.0000000000000000001", utf8, "%lc %Lf", &character, &extended) !=
            2 ||
        character != 0x4e2d || extended <= 1.0L || MB_CUR_MAX != 1 ||
        sscanf("", "%d", &number) != EOF)
        return 4;
    if (swprintf_l(wide, 128, utf8, L"%ls:%d:%.2Lf", L"\u4e2d", 42, 3.5L) != 9 ||
        wcscmp(wide, L"\u4e2d:42:3.50") || swprintf(wide, 3, L"long") >= 0)
        return 5;
    if (sprintf(text, "%ld/%llu", -5L, 17ULL) != 5 || strcmp(text, "-5/17") || freelocale(utf8))
        return 6;
    puts("format:locale-explicit multibyte wide scanf allocation long-double");
    return 0;
}
