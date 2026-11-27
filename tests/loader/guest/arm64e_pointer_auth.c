#ifdef MINE_AUTH_DEPENDENCY
int arm64e_shared(int value) { return value + 5; }
const int arm64e_shared_data[2] = {17, 33};
#else
#include <ptrauth.h>

typedef __UINTPTR_TYPE__ Word;
typedef int (*Operation)(int);

struct Fixups {
    Operation local;
    Operation __ptrauth(0, 1, 0x742d) external;
    const int *__ptrauth(2, 1, 0x5135) data;
    const int *plain;
    const int *bind_with_addend;
    Word weak_null;
};

volatile struct Fixups arm64e_fixups __attribute__((section("__DATA,__mine_auth"))) = {0};
const int arm64e_local_data = 49;
const int arm64e_plain_data = 71;

int arm64e_local(int value) { return value + 3; }

static __attribute__((noinline)) int invoke(Operation function, int value) {
    return function(value);
}

static __attribute__((noinline)) Word load_pair_first(Word base, Word expected_address) {
    Word value;
    __asm__ volatile("ldrab %0, [%1, #-8]!" : "=&r"(value), "+r"(base) :: "memory");
    return base == expected_address ? value : 0;
}

int main(int argc, char **argv) {
    if (*arm64e_fixups.data != 49 || *arm64e_fixups.plain != 71 ||
        *arm64e_fixups.bind_with_addend != 33 || arm64e_fixups.weak_null)
        return 1;
    unsigned total = 0;
    for (int index = 0; index < 64; ++index) {
        total += invoke(arm64e_fixups.local, index);
        total += arm64e_fixups.external(index);
    }
    if (total != 4544) return 2;

    Word pair[] = {0x12345678, 0x9abcdef0};
    Word signed_base = (Word)ptrauth_sign_unauthenticated(&pair[1], ptrauth_key_asdb, 0);
    Word observed = 0;
    for (unsigned index = 0; index < 64; ++index)
        observed += load_pair_first(signed_base, (Word)&pair[0]);
    if (observed != 64 * pair[0]) return 3;
    const Word code = ptrauth_sign_generic_data((void *)pair, 0x6442);
    if ((code & 0xfffffffful) || code != ptrauth_sign_generic_data((void *)pair, 0x6442) ||
        !(code | ptrauth_sign_generic_data((void *)pair, 0x1964) |
          ptrauth_sign_generic_data((void *)pair, 0x922d))) return 4;

    if (argc > 1 && argv[1][0] == 'l')
        return (int)load_pair_first(signed_base ^ (1ul << 48), (Word)&pair[0]);
    if (argc > 1 && argv[1][0] == 'b') {
        const Operation original = arm64e_fixups.local;
        Word bits;
        __builtin_memcpy(&bits, &original, sizeof(bits));
        bits ^= 1ul << 48;
        Operation changed;
        __builtin_memcpy(&changed, &bits, sizeof(bits));
        return invoke(changed, argc);
    }
    return 0;
}
#endif
