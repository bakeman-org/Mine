set -xe

cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release   -DMINE_GUEST_CLANG="$PWD/.cache/llvm-build/bin/clang"   -DMINE_GUEST_LD="$PWD/.cache/llvm-build/bin/ld64.lld"   -DMINE_GUEST_AR="$PWD/.cache/llvm-build/bin/llvm-ar"
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release   -DMINE_GUEST_CLANG="$PWD/.cache/llvm-build/bin/clang"   -DMINE_GUEST_LD="$PWD/.cache/llvm-build/bin/ld64.lld"   -DMINE_GUEST_AR="$PWD/.cache/llvm-build/bin/llvm-ar"

cmake --build build