/* Module 3A fixture: DLL with a TLS callback. Used only to check that the tool refuses it (decision I).
 */
#include <windows.h>

static VOID NTAPI bs3a_tls_cb(PVOID h, DWORD reason, PVOID reserved) {
    (void)h;
    (void)reason;
    (void)reserved;
}

#if defined(_MSC_VER)
static __declspec(thread) int g_tls_value = 0;
#pragma data_seg(".CRT$XLB")
PIMAGE_TLS_CALLBACK bs3a_tls_callbacks[] = { bs3a_tls_cb, NULL };
#pragma data_seg()
#else
static __thread int g_tls_value = 0;
__attribute__((section(".CRT$XLB"), used)) PIMAGE_TLS_CALLBACK bs3a_tls_callbacks[] = { bs3a_tls_cb, NULL };
#endif

__declspec(dllexport) int bs3a_tls_fn(void) {
    g_tls_value++;
    return g_tls_value;
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, LPVOID reserved) {
    (void)inst;
    (void)reason;
    (void)reserved;
    return TRUE;
}
