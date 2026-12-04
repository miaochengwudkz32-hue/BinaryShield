/* Module 3A fixture: DLL with one export whose result is a referenced string literal.
 * The export name "bs3a_export_fn" must stay readable in the protected file.
 */
#include <windows.h>

__declspec(dllexport) const char *bs3a_export_fn(void) {
    return "BS3A_SECRET_DLL_0004";
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, LPVOID reserved) {
    (void)inst;
    (void)reason;
    (void)reserved;
    return TRUE;
}
