// Module 3A fixture: the secret is used while the CRT runs static constructors,
// i.e. before main(). Expected output: "ctor:BS3A_SECRET_CTOR_0005", exit code 0.
// secret() is noinline so the compiler cannot fold the literal into immediate stores.
#include <cstdio>
#include <string>

#if defined(_MSC_VER)
static __declspec(noinline) const char *secret(void) { return "BS3A_SECRET_CTOR_0005"; }
#else
static __attribute__((noinline)) const char *secret(void) { return "BS3A_SECRET_CTOR_0005"; }
#endif

static std::string g_name(secret());

int main() {
    std::printf("ctor:%s\n", g_name.c_str());
    return 0;
}
