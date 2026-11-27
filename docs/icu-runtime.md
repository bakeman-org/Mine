# ICU and binary64 math

Mine builds `/usr/lib/libicucore.A.dylib` from the official
[Apple ICU-531.48](https://github.com/apple-oss-distributions/ICU/tree/c9613c452b84ab0bea6f86c40e914c406bbaef4a)
release (ICU 53.1). This supplies a prerequisite for the CoreFoundation port;
CoreFoundation and Foundation are not implemented by this library.

## Sources and data

The archive SHA-256 is
`9fed0b1addbb6e737ded875a9f96a56b6975978dc8820be3e6b26f0aaf1aa6f6`.
`third_party/recipes/icu.json` lists all 366 common/i18n translation units,
including Apple's locale, break and formatting extensions. The patch has three
files: correct two old C++ temporary-construction expressions for modern Clang,
skip three unavailable headers used only inside upstream `#if 0` dictionary
code, and make installed headers default to Darwin's unversioned C symbols.
No API implementation is replaced with a success stub.

`tools/prepare_icu.py` makes a patched build copy and builds native ICU tools
with the locked Clang. GNU make and the Linux development environment are build
requirements. These native tools package the locked upstream text resources and
supplied, non-executable Unicode tables. The tables are official data inputs,
not macOS library extracts; this recipe does not regenerate every table from
Unicode text. The build records all upstream files, commands, compiler settings,
tool hashes and the resulting resource-list/package hashes.

The current package has 3,185 entries and 24,440,240 bytes, SHA-256
`c713187d386e354fbbddb53334f9aacd5a82e8a3bb741a8fbff5a598104f7e7c`.
It is embedded in the Mach-O image as aligned, read-only data. The runtime does
not load a native ELF ICU library or need an external ICU data directory.
Guest builds use Mine/LLVM headers, source-built libc++, the UTF-8 default
charset and ICU's existing stdio file loader. Native tool libraries are not
installed. The patched source, public headers, recipe, patch, complete license
and Unicode terms are installed alongside the runtime.

## Math dependency

`/usr/lib/system/libsystem_m.dylib` uses unmodified translation units from
[OpenLibm v0.8.7](https://github.com/JuliaMath/openlibm/tree/9fbeafcd4f1b6ef6aa3946c1c8faead50f38a94d).
The archive hash is
`2346b096b515a4c1712c02ea2fc48645d9e2ccf195648a7e41a3f761688227a6`.
libSystem reexports its 17 binary64 functions: `acos`, `asin`, `atan`, `atan2`,
`ceil`, `copysign`, `cos`, `fabs`, `floor`, `fmod`, `log`, `modf`, `pow`,
`scalbn`, `sin`, `sqrt` and `tan`. Square root uses the upstream x86_64
assembly; the other functions and argument-reduction kernels use upstream C.
VLC also uses the binary32 floor and rounding family from the same archive. The guest library has no host-libm dependency.

Strict floating-point compilation preserves observable IEEE exception flags.
Without it, Clang folded the constant division in `log(0)` to negative infinity
without raising divide-by-zero; the executable probe caught this. The profile
does not add an errno wrapper, implement the entire C math library, or claim
complete rounding-mode/native-Apple parity. Other precision types remain pending.

## Darwin adapters and checks

`tzset`, `tzname`, `timezone` and `daylight` expose a guest-owned state snapshot
from the Linux time-zone service, using the declarations in the official
[Darwin time header](https://github.com/apple-oss-distributions/Libc/blob/Libc-1439.141.1/include/time.h).
Initialization occurs after the CRT environment
is available, including before Objective-C initialization. `localtime` and
`mktime` refresh that state; direct `_NSGetEnviron` replacements are respected.
Time-zone names are borrowed strings owned by the host service. Concurrent
environment mutation/unsynchronized reads of these public globals do not gain
additional guarantees. `strnlen` reads at most its requested bound.

Five additional probes exercise:

- UTF-8/UTF-16, supplementary characters, malformed input, NFC, German/Turkish
  casing, Shift_JIS conversion, phonebook collation, Thai dictionary breaks,
  regex matches and Apple's region-language API.
- Localized number/currency formatting and parsing, calendar conversion and a
  historical daylight-saving transition using ICU's packaged data.
- Simultaneous first use from six threads, independent converters/formatters,
  shared normalization, cleanup after joining, and reinitialization.
- Binary64 numeric results, signed zero, subnormals, huge-argument reduction,
  and actual SSE invalid/divide-by-zero flags. Huge sine/cosine constants were
  independently calculated with 450-digit decimal arithmetic.
- POSIX time-zone settings, DST, epoch round trips, direct CRT environment
  replacement, and bounded strings adjacent to an inaccessible VM page.

ICU probes run with a nonexistent `ICU_DATA` directory. The isolated verifier
rebuilds data and both Mach-O libraries offline, then compiles and runs all five
probes using only the installed SDK. The historical ICU/Unicode/time-zone data
version is explicit; this is not a claim of current locale data or compatibility
with applications requiring a newer ICU ABI. Native macOS comparison is pending.

## Darwin iconv client ABI

Mine's MIT adapter in `src/runtime/iconv/iconv.c` links the three Darwin iconv
entry points to the existing locked guest ICU. The installed SDK includes
`iconv.h`; the Mach-O install name is `/usr/lib/libiconv.2.dylib` with
compatibility version 7.0. A descriptor owns separate decoders and encoders.
Only completed input characters or completed shifts advance the caller's
pointers. Stateful converters commit a trial conversion after its bytes fit.
Resetting an ISO-2022-JP encoder can itself require output space.

The same Intel Mach-O client was run on Mine and on macOS 26.6.2 (25G83).
`tests/integration/iconv-tahoe-x86_64.txt` contains its native output, consumed
by the regression suite. It records output bytes, input consumption, return
values and error codes for UTF-8, UTF-16/32, Latin-1, CP1252, Shift_JIS,
ISO-2022-JP and ASCII. The default empty encoding name selects UTF-8 in
this profile. Generic UTF-16/32 output uses a big-endian BOM; an explicit
reset does not repeat the UTF-16 BOM in the same descriptor.

The supported text domain is Unicode scalar values. A separate negative
probe found that the native client accepts the out-of-range UTF-32 value
0x41000000 and emits six legacy UTF-8 bytes. Mine's ICU returns Darwin
EILSEQ at that input. Optional conversion modifiers such as //TRANSLIT and
//IGNORE are outside this subset. The VLC binary handles its ISO_6937 and
ISO_6937-2 to UTF-8 special cases internally. Detailed results are in
`artifacts/iconv-runtime/comparison.json`.

## CoreFoundation assessment

The next source candidate is official
[CF-1153.18](https://github.com/apple-oss-distributions/CF/tree/dc54c6bb1c1e5e0b9486c1d26dd5bef110b20bf3),
archive SHA-256 `233e123902341ef0fe97a7deeae33b0b71814d3f53180b9d6eb67449d3804d4e`.
It remains an evaluated source, not a built runtime component. Its published
`CFInternal.h` disables ObjC dispatch and ISA selection, and `CFRuntime.c`
disables generic ObjC forwarding. Those portions require original bridging
code with the real objc4 runtime. Darwin services, RunLoop, Bundle/resource
behavior and Foundation class implementations also remain work. The original
VLC still stops at its missing CoreFoundation dependency. Neither extracted
macOS libraries nor `mac-on-wayland` participate in these builds.
