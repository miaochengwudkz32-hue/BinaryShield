/* Module 3A fixture (never protected): loads the DLL named on the command line,
 * calls bs3a_export_fn and prints "dll:<result>".
 */
#include <stdio.h>
#include <windows.h>

typedef const char *(*export_fn)(void);

int main(int argc, char **argv) {
    HMODULE m;
    export_fn f;
    if (argc < 2) {
        return 64;
    }
    m = LoadLibraryA(argv[1]);
    if (m == NULL) {
        return 66;
    }
    f = (export_fn)GetProcAddress(m, "bs3a_export_fn");
    if (f == NULL) {
        FreeLibrary(m);
        return 65;
    }
    printf("dll:%s\n", f());
    FreeLibrary(m);
    return 0;
}
