// SPDX-License-Identifier: MIT
#include "bundle.hpp"
#include "app_environment.hpp"
#include "crash_report.hpp"
#include "disk_image.hpp"
#include "verbose.hpp"
#include "../platform/window_gl.hpp"
#include "../bridge/guest_target.hpp"
#include "commpage.hpp"
#include "loader.hpp"
#include "supervisor.hpp"
#include "syscall_dispatch.hpp"
#include <cerrno>
#include <cctype>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <sstream>
#include <sys/socket.h>
#include <sys/utsname.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/prctl.h>
#endif

extern char **environ;
namespace mine {
static constexpr char commpage_retry[] = "_MINE_COMMPAGE_LAYOUT_RETRIED";

static void prepare_native_commpage(char *const argv[], bool already_retried) {
    try {
        initialize_commpage();
    } catch (const CommpageAddressInUse &) {
        if (already_retried) throw;
        // The child would inherit this address layout through fork. Exec the
        // running inode before exposing any guest PID, retaining the task FD.
        if (::setenv(commpage_retry, "1", 1))
            throw Error("commpage_mapping", std::string("cannot record commpage retry: ") + std::strerror(errno), "system");
        ::execv("/proc/self/exe", argv);
        const int error = errno;
        throw Error("commpage_mapping", std::string("cannot retry commpage allocation: ") + std::strerror(error), "system");
    }
}

static fs::path runtime_path() {
    if (auto env = std::getenv("MINE_RUNTIME"))
        return fs::absolute(env);
    auto exe = fs::canonical("/proc/self/exe");
    auto prefix = exe.parent_path().parent_path();
    if (fs::exists(prefix / "runtime/usr/lib/libSystem.B.dylib"))
        return prefix / "runtime";
    return prefix / "lib/mine/runtime";
}
static int doctor(const fs::path &runtime) {
    utsname host{};
    uname(&host);
    bool present = fs::is_regular_file(runtime / "usr/lib/libSystem.B.dylib") &&
                   fs::is_regular_file(runtime / "usr/lib/system/libunwind.dylib") &&
                   fs::is_regular_file(runtime / "usr/lib/libc++abi.dylib") &&
                   fs::is_regular_file(runtime / "usr/lib/libc++.1.dylib");
    bool backend_ok = supervise([] { return 0; }) == 0;
    std::cout
        << "{\"host\":" << json(host.sysname) << ",\"architecture\":" << json(host.machine)
        << ",\"page_size\":" << sysconf(_SC_PAGESIZE) << ",\"runtime\":" << json(runtime.string())
        << ",\"runtime_present\":" << (present ? "true" : "false")
        << ",\"syscall_supervision\":" << (backend_ok ? "true" : "false")
        << ",\"syscall_backend\":" << json(sud_enabled() ? "sud" : "ptrace")
        << ",\"guest_target\":" << json(selected_guest_target())
        << ",\"execution\":\"x86_64 Mach-O "
           "LC_MAIN or LC_UNIXTHREAD\",\"supported\":[\"dyld_info\",\"export_trie\",\"chained_64\",\"tlv\","
           "\"tls_initializers\",\"blocked_io_cancellation\",\"dlclose_unmapping\",\"eager_binding\",\"pthread_tsd\",\"deferred_cancellation\",\"asynchronous_cancellation\","
           "\"compact_unwind\",\"dwarf_unwind\",\"guest_cxx_exceptions\",\"guest_rtti\","
           "\"libcxx\",\"locale\",\"buffered_stdio\",\"inode64_filesystem\",\"unfair_locks\"],"
           "\"cocoa_frameworks\":{\"Foundation\":"
        << (fs::is_regular_file(runtime /
                                "System/Library/Frameworks/Foundation.framework/Foundation")
                ? "true"
                : "false")
        << ",\"AppKit\":"
        << (fs::is_regular_file(runtime / "System/Library/Frameworks/AppKit.framework/AppKit")
                ? "true"
                : "false")
        << ",\"Metal\":" << (fs::is_regular_file(runtime / "System/Library/Frameworks/Metal.framework/Metal") ? "true" : "false")
        << "},\"swift_runtime\":" << (fs::is_regular_file(runtime / "usr/lib/swift/libswiftCore.dylib") ? "true" : "false")
        << ",\"arm64_execution\":\"experimental cached A64 user-mode translation\","
           "\"arm64_cocoa_runtime\":" << (fs::is_regular_file(runtime /
               "arm64/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit") ? "true" : "false")
        << ",\"arm64e_pointer_auth\":\"process-local software keys, chained fixups and selected C callback ABIs\","
           "\"not_implemented\":[\"arm64e shared cache, tagged addresses and remaining callback ABIs\",\"libc++ experimental libraries\",\"unwind across host callbacks\"],"
           "\"sandbox\":false}\n";
    return present && backend_ok && sysconf(_SC_PAGESIZE) == 4096 ? 0 : 1;
}
} // namespace mine
int main(int argc, char **argv) {
    using namespace mine;
    install_crash_reporter();
    const bool retried_commpage = std::getenv(commpage_retry) != nullptr;
    if (retried_commpage) ::unsetenv(commpage_retry);
#ifdef __linux__
    // Diagnostic builds can opt into external stack sampling (eu-stack/perf)
    // without weakening the default Yama ptrace scope for normal runs.
    if (std::getenv("MINE_ALLOW_PTRACE"))
        prctl(PR_SET_PTRACER, PR_SET_PTRACER_ANY, 0, 0, 0);
#endif
    try {
        if (argc < 2) {
            std::cerr << R"(Usage: mine <command> [OPTIONS] [ARGS...]

Commands:
  run      Run a macOS application or Mach-O executable
  inspect  Show Mach-O architecture and details
  doctor   Check runtime environment and capabilities

Run options:
  --runtime DIR         Guest runtime directory (default: ./build/runtime/ or
                        <prefix>/lib/mine/runtime)
  --guest-target TARGET Guest macOS version target: auto|12.0.0|13.0.0|...
  --arch ARCH           CPU architecture for run/inspect: x86_64|arm64
  --verbose             Print detailed launch and runtime events to stderr

Input:
  FILE       Mach-O executable (.app/Contents/MacOS/program)
  APP        .app bundle directory
  IMAGE      .dmg disk image (auto-mounted; first top-level .app is launched)

Examples:
  mine run --verbose build/runtime/usr/bin/ls
  mine run --runtime build/runtime/ Shotcut.app
  mine run --runtime build/runtime/ shotcut-macos.dmg
  mine inspect Shotcut.app/Contents/MacOS/Shotcut
  mine doctor --runtime build/runtime/)";
            std::cerr << '\n';
            return 2;
        }
        std::string command = argv[1];
        if (std::getenv("MINE_VERBOSE")) verbose_mode.store(true, std::memory_order_relaxed);
        verbose_event("start", "mine " + command);
        if (command == "__exec" || command == "__exec_arm64") {
            if (argc < 5)
                throw Error("arguments", "missing guest process replacement arguments", "input");
            const auto path = fs::absolute(argv[4]);
            const uint32_t cpu = command == "__exec_arm64" ? cpu_arm64 : cpu_x86_64;
            select_guest_target(argv[3], cpu);
            if (cpu == cpu_x86_64) prepare_native_commpage(argv, retried_commpage);
            std::vector<std::string> args(argv + 5, argv + argc);
            run_replaced_guest([&] {
                Loader loader(fs::absolute(argv[2]), cpu);
                return loader.run(path, args, environ);
            }, cpu == cpu_arm64 ? Execution::Translated : Execution::Native);
        }
        fs::path runtime;
        int index = 2;
        std::string target="auto";
        uint32_t requestedCpu = 0;
        bool saw_runtime=false,saw_target=false;
        while(index<argc) {
            std::string option=argv[index];
            if(option!="--runtime" && option!="--guest-target" && option!="--arch" && option!="--verbose")break;
            if(option=="--verbose") { verbose_mode.store(true, std::memory_order_relaxed); ++index; continue; }
            if(index+1>=argc)throw Error("arguments","missing value for "+option,"input");
            if(option=="--runtime") {
                if(saw_runtime)throw Error("arguments","duplicate --runtime","input");
                saw_runtime=true;runtime=fs::absolute(argv[index+1]);
            } else if (option=="--guest-target") {
                if(saw_target)throw Error("arguments","duplicate --guest-target","input");
                saw_target=true;target=argv[index+1];
            } else {
                if(requestedCpu)throw Error("arguments","duplicate --arch","input");
                std::string_view arch = argv[index+1];
                if (arch == "x86_64") requestedCpu = cpu_x86_64;
                else if (arch == "arm64") requestedCpu = cpu_arm64;
                else throw Error("arguments","expected x86_64 or arm64 for --arch","input");
            }
            index+=2;
        }
        if (command == "doctor") {
            if (requestedCpu) throw Error("arguments", "--arch is for inspect or run", "input");
            if(target=="auto")select_guest_target_for_image(0);else select_guest_target(target);
            return doctor(saw_runtime ? runtime : runtime_path());
        }
        if (index >= argc)
            throw Error("arguments", "missing Mach-O or app path", "input");
        // A .dmg input is attached read-only with the same disk-image helpers
        // the guest hdiutil drives, and its .app bundle is installed into
        // Applications before being launched.
        fs::path input_path = argv[index];
        std::string extension = input_path.extension().string();
        for (auto &c : extension) c = char(std::tolower((unsigned char)c));
        const bool from_image = fs::is_regular_file(input_path) && extension == ".dmg";
        // Attachments exist only for the duration of the launch: the guard
        // detaches the mounted volume once the guest exits, so repeated
        // launches stop leaving /dev/loop* and /media entries behind.
        AttachmentGuard image_mounts;
        if (from_image) {
            const fs::path apfs_helper =
                (saw_runtime ? runtime : runtime_path()) / "usr/libexec/mine/apfs-fuse";
            std::error_code unresolved;
            const fs::path image = fs::canonical(input_path, unresolved);
            const fs::path applications = command == "run" ? applications_directory() : fs::path();
            // A .dmg installs into Applications like a Finder drag: the bundle
            // is copied out, the read-only volume is released and the installed
            // copy is launched. An installed copy that still matches the image
            // is reused, so a repeat launch skips decoding and mounting.
            fs::path installed;
            if (!unresolved)
                installed = installed_bundle_for_image(image.string(), applications);
            if (!installed.empty())
                input_path = installed;
            else {
                input_path = resolve_disk_image(input_path, apfs_helper, image_mounts);
                const fs::path copy = install_bundle(input_path, image.string(), applications);
                if (!copy.empty()) {
                    for (auto &entity : image_mounts.entities)
                        detach_mounted_entity(entity);
                    image_mounts.entities.clear();
                    input_path = copy;
                }
            }
        }
        std::string bundle_minimum;
        auto path = application(input_path, &bundle_minimum);
        verbose_event("bundle", "guest executable " + path.string() +
                      (bundle_minimum.empty() ? std::string() : " (bundle minimum " + bundle_minimum + ")"));
        const bool gui_app_launch=command=="run" && (fs::is_directory(argv[index]) || from_image);
        if (command == "inspect") {
            std::cout << MachO(path, requestedCpu).inspect() << '\n';
            return 0;
        }
        std::error_code probe_error;
        const auto probe_path = fs::canonical(path, probe_error);
        auto image = std::make_unique<MachO>(probe_error ? path : probe_path, requestedCpu);
        const uint32_t cpu = image->cpu, minimum = image->minimum_os;
        if (cpu != cpu_x86_64 && cpu != cpu_arm64)
            throw Error("architecture","unsupported execution architecture " + MachO::architecture(cpu));
        if(target=="auto")select_guest_target_for_image(minimum, bundle_minimum, cpu);
        else select_guest_target(target, cpu);
        verbose_event("target", "guest " + MachO::architecture(cpu) + ", deployment target " + version(minimum) +
                      ", guest-target " + (target=="auto" ? "auto" : target));
        int report_fd = -1;
        if (command == "__task") {
            int type = 0;
            socklen_t size = sizeof(type);
            if (getsockopt(3, SOL_SOCKET, SO_TYPE, &type, &size) || type != SOCK_SEQPACKET)
                throw Error("arguments", "missing task supervisor channel", "input");
            report_fd = 3;
        } else if (command != "run")
            throw Error("arguments", "unknown command: " + command, "input");
        // An NSTask can re-execute the running launcher after its file has
        // been replaced. Its explicit runtime does not depend on that path.
        if (!saw_runtime)
            runtime = runtime_path();
        verbose_event("runtime", "runtime " + runtime.string() + ", syscall backend " +
                      std::string(sud_enabled() ? "sud" : "ptrace"));
        if (cpu == cpu_x86_64) prepare_native_commpage(argv, retried_commpage);
        std::vector<std::string> app_environment;
        std::vector<char *> app_environment_pointers;
        char **initial_environment=environ;
        if(gui_app_launch) {
            app_environment=initial_app_environment(environ);
            for(auto &value:app_environment)app_environment_pointers.push_back(value.data());
            app_environment_pointers.push_back(nullptr);
            initial_environment=app_environment_pointers.data();
        }
        std::vector<std::string> args;
        args.push_back(fs::absolute(path).string());
        for (int i = index + 1; i < argc; ++i)
            args.emplace_back(argv[i]);
        if (cpu == cpu_arm64) runtime /= "arm64";
        verbose_event("loader", "starting guest " + path.string() + " with " + std::to_string(args.size() - 1) + " arguments");
        return supervise(
            [&] {
                if(gui_app_launch)wayland_note_application_launch();
                Loader loader(runtime, cpu);
                return loader.run(path, args, initial_environment, std::move(image));
            },
            report_fd, cpu == cpu_arm64 ? Execution::Translated : Execution::Native);
    } catch (const Error &e) {
        std::cerr << "{\"error\":" << json(e.code) << ",\"category\":" << json(e.category)
                  << ",\"message\":" << json(e.what()) << "}\n";
        return 125;
    } catch (const std::exception &e) {
        std::cerr << "{\"error\":\"host_error\",\"category\":\"host\",\"message\":"
                  << json(e.what()) << "}\n";
        return 125;
    }
}
