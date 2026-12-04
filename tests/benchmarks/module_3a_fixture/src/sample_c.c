/* Module 3A fixture: plain C program whose string literals are referenced by code.
 * Expected output: "ascii:BS3A_SECRET_ASCII_0001" and "wide:BS3A_SECRET_WIDE_0002", exit code 7.
 */
#include <stdio.h>
#include <wchar.h>

static const char *pick_ascii(int n) {
    return (n >= 0) ? "BS3A_SECRET_ASCII_0001" : "never";
}

static const wchar_t *pick_wide(int n) {
    return (n >= 0) ? L"BS3A_SECRET_WIDE_0002" : L"never";
}

int main(int argc, char **argv) {
    const char *a = pick_ascii(argc);
    const wchar_t *w = pick_wide(argc);
    size_t i;
    (void)argv;
    printf("ascii:%s\n", a);
    printf("wide:");
    for (i = 0; i < wcslen(w); i++) {
        putchar((char)w[i]);
    }
    putchar('\n');
    return 7;
}
